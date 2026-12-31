import Foundation

public enum Target { case muted, blocked, live, restore }
public enum AudioState: Equatable {
    case muted, live, disabled, idle, noDevice, error([String])
}

// Serialized by the owner. Hardware notifications, periodic audits and user
// actions all use this same reconciliation path.
public final class Silencer {
    private let controller: MicrophoneController
    private let log: RecoveryStore
    private typealias Attempt = MicrophoneController.Attempt
    private var active: [String: Attempt] = [:]
    public private(set) var deviceStates: [String: AudioState] = [:]
    // Presentation hint only. The audio result remains an error until verified.
    public private(set) var awaitingReadback = false
    public var dualMutedUIDs: Set<String> { controller.dualMutedUIDs }
    public var pendingUIDs: Set<String> { Set(log.entries.keys) }
    public private(set) var restoreIssues: [String] = []

    public init(io: ControlIO, recoveryFile: URL) throws {
        log = try RecoveryLog(url: recoveryFile)
        controller = MicrophoneController(io: io, log: log)
    }

    public func reconcile(_ inventory: Inventory, selectedUIDs: Set<String>, target: Target,
                          dualMuteUIDs: Set<String> = [],
                          now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> AudioState {
        let wanted: Set<String> = target == .restore ? [] : selectedUIDs
        var next: [String: Attempt] = [:]
        var failures: [String] = []
        var pendingReads = 0
        awaitingReadback = false
        deviceStates = [:]
        controller.beginAudit()
        restoreIssues = []

        // One failing input must not prevent the others from being muted.
        for device in inventory.devices where wanted.contains(device.uid) {
            let uid = device.uid
            var attempt = Attempt(object: device.object, channels: device.channels, target: target)
            do {
                deviceStates[uid] = try controller.apply(device, target: target, dualMuteUIDs: dualMuteUIDs,
                                                         prior: active[uid], attempt: &attempt, now: now)
            } catch {
                if (error as? ControlFailure)?.awaitingReadback == true { pendingReads += 1 }
                let reason = "\(device.name) — \(error.localizedDescription)"
                failures.append(reason)
                deviceStates[uid] = .error([reason])
            }
            next[uid] = attempt
        }

        // Restore deselected inputs even when the last checkbox was cleared.
        // Disconnected devices keep their journal entries until they return.
        for device in inventory.devices where !wanted.contains(device.uid) && log.entries[device.uid] != nil {
            do {
                try controller.restore(device, now: now, force: active[device.uid] != nil)
            } catch { restoreIssues.append("\(device.name) — \(error.localizedDescription)") }
        }
        active = next
        if target == .restore {
            let errors = inventory.issues + restoreIssues
            return errors.isEmpty ? .disabled : .error(errors)
        }
        // An incomplete scan cannot confirm that a missing mic is disconnected.
        if next.count < wanted.count { failures += inventory.issues }
        if !failures.isEmpty {
            awaitingReadback = pendingReads == failures.count && restoreIssues.isEmpty
                && (target != .live || pendingReads == next.count)
            return .error(failures)
        }
        if next.isEmpty { return wanted.isEmpty ? .idle : .noDevice }
        return target == .live ? .live : .muted
    }
}
