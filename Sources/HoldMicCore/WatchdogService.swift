import Foundation

public enum WatchdogService {
    /// Only a complete line may change ownership. Process a buffered DISARM
    /// before EOF, even when the parent closes both descriptors at once.
    public static func run(folder: URL, io: ControlIO, inventory: () -> Inventory) {
        _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
        func respond(_ message: String) {
            let line = message + "\n"
            _ = line.withCString { Darwin.write(STDOUT_FILENO, $0, line.utf8.count) }
        }
        respond("READY")
        guard let line = readLine(), line.hasPrefix("ARM("), line.hasSuffix(")"),
              let session = UUID(uuidString: String(line.dropFirst(4).dropLast())) else { return }
        respond("ARMED(\(session))")
        while let line = readLine() {
            if line == "DISARM(\(session))" {
                respond("DISARMED(\(session))")
                return
            }
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while ProcessInfo.processInfo.systemUptime < deadline {
            if let lock = SessionLock(folder: folder) {
                withExtendedLifetime(lock) {
                    guard let log = try? RecoveryLog(url: folder.appendingPathComponent("recovery.json"),
                                                     allowMigration: false) else { return }
                    let state = log.journal
                    guard state.sessionID == session, state.privacyEnabled, !state.selectedUIDs.isEmpty,
                          ProtectionPolicy.interrupted(state) else { return }
                    try? emergencyMute(log, io: io, inventory: inventory, deadline: deadline)
                }
                return
            }
            Thread.sleep(forTimeInterval: 0.08)
        }
    }

    static func emergencyMute(_ log: RecoveryLog, io: ControlIO, inventory: () -> Inventory,
                              deadline: TimeInterval, clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                              wait: (TimeInterval) -> Void = Thread.sleep(forTimeInterval:)) throws {
        let state = log.journal
        let protected = state.selectedUIDs.filter {
            state.devices[$0] == nil || state.devices[$0]?.disposition == .controlled
        }
        let controller = MicrophoneController(io: MuteOnlyIO(base: io), log: log)
        var attempts: [String: MicrophoneController.Attempt] = [:]
        var verified = [String: AudioState]()
        while clock() < deadline {
            let current = inventory()
            verified = [:]
            var retry = !current.issues.isEmpty
            for device in current.devices where protected.contains(device.uid) {
                guard clock() < deadline else { break }
                let uid = device.uid
                let dual = state.blocked || state.dualMuteUIDs.contains(uid)
                var attempt = MicrophoneController.Attempt(object: device.object, channels: device.channels,
                                                            target: dual ? .blocked : .muted)
                if let old = attempts[uid], old.object == device.object, old.channels == device.channels {
                    attempt = old
                }
                do {
                    try controller.emergencyMute(device, dual: dual, now: clock(), attempt: &attempt)
                    verified[uid] = .muted
                } catch { retry = true }
                attempts[uid] = attempt
            }
            if !retry { break }
            wait(min(0.08, max(0, deadline - clock())))
        }
        try log.update { journal in
            journal.lifecycle = .recovering
            journal.terminationReason = .unexpected
            for uid in protected { journal.devices[uid]?.verifiedMuted = verified[uid] == .muted }
        }
    }
}

/// Defense in depth at the only write boundary used by the helper.
private struct MuteOnlyIO: ControlIO {
    let base: ControlIO
    func read(_ control: Control, on device: InputDevice) throws -> Float? {
        try base.read(control, on: device)
    }
    func writable(_ control: Control, on device: InputDevice) -> Bool {
        base.writable(control, on: device)
    }
    func write(_ value: Float, to control: Control, on device: InputDevice) throws {
        guard value == control.silent else { throw JournalError.incompatible }
        try base.write(value, to: control, on: device)
    }
}
