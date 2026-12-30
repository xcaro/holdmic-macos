import Foundation

public enum Target { case muted, blocked, live, restore }
public enum AudioState: Equatable {
    case muted, live, disabled, idle, noDevice, error([String])
}

// Serialized by the owner. Hardware notifications, periodic audits and user
// actions all use this same reconciliation path.
public final class Silencer {
    private let io: ControlIO
    private let log: RecoveryLog
    private struct Attempt {
        let object: UInt32
        let channels: UInt32
        let target: Target
        var failedSince: TimeInterval?
        var confirmedPlan: [Control]?
    }

    private var active: [String: Attempt] = [:]
    public private(set) var deviceStates: [String: AudioState] = [:]
    // Presentation hint only. The audio result remains an error until verified.
    public private(set) var awaitingReadback = false
    public private(set) var dualMutedUIDs: Set<String> = []
    private var lastWrite: [String: TimeInterval] = [:]
    public var pendingUIDs: Set<String> { Set(log.entries.keys) }
    public private(set) var restoreIssues: [String] = []

    public init(io: ControlIO, recoveryFile: URL) throws {
        self.io = io
        log = try RecoveryLog(url: recoveryFile)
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
        dualMutedUIDs = []
        restoreIssues = []

        // One failing input must not prevent the others from being muted.
        for device in inventory.devices where wanted.contains(device.uid) {
            let uid = device.uid
            let prior = active[uid]
            let changed = prior?.object != device.object || prior?.channels != device.channels
            var attempt = Attempt(object: device.object, channels: device.channels, target: target)
            if let prior, !changed && prior.target == target { attempt = prior }
            do {
                let before = Reading(device, io: io)
                if target == .muted || target == .blocked {
                    let force = prior?.target == .live || (changed && log.entries[uid] != nil)
                    let dual = target == .blocked || dualMuteUIDs.contains(uid)
                    try mute(device, before, now: now, force: force, dual: dual, attempt: &attempt)
                    deviceStates[uid] = .muted
                } else {
                    if prior?.target != .live || changed {
                        try open(device, before, now: now)
                    }
                    // Do not fight an external mute while live.
                    let after = Reading(device, io: io)
                    guard !after.plans(channels: device.channels).isEmpty, after.failures.isEmpty else {
                        throw Failure("Cannot confirm live input")
                    }
                    if after.isSilent(channels: device.channels) {
                        // Gain and mute can generate separate notifications for one write.
                        let recentWrite = lastWrite[uid].map { now - $0 < 0.2 } ?? false
                        throw Failure("Cannot confirm live input", awaitingReadback: recentWrite && before.failures.isEmpty)
                    }
                    deviceStates[uid] = .live
                }
            } catch {
                if (error as? Failure)?.awaitingReadback == true { pendingReads += 1 }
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
                try restore(device, Reading(device, io: io), now: now, force: active[device.uid] != nil)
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

    private func capture(_ device: InputDevice, _ before: Reading, plan: [Control]) throws {
        // Some hardware couples gain and mute. Snapshot both before any write.
        var saved = log.entries[device.uid] ?? []
        for key in before.writable where !saved.contains(where: { $0.control == key }) {
            guard let original = before.values[key] else { throw Failure("Missing original value") }
            saved.append(Original(control: key, value: original, used: false))
        }
        for i in saved.indices where plan.contains(saved[i].control) { saved[i].used = true }
        try log.save(saved, uid: device.uid)
    }

    private func open(_ device: InputDevice, _ before: Reading, now: TimeInterval) throws {
        // A selected mic may reconnect while the talk key is down.
        // Capture it before lifting any native mute, never raise zero gain.
        if log.entries[device.uid] == nil {
            guard let plan = before.plans(channels: device.channels).first else {
                throw Failure("Cannot confirm live input")
            }
            let muted = plan.filter { $0.kind == .mute && before.values[$0] == 1 }
            if muted.isEmpty { return }
            try capture(device, before, plan: muted)
        }
        try applyOriginals(device, before, live: true, now: now, force: true)
    }

    private func mute(_ device: InputDevice, _ before: Reading, now: TimeInterval,
                      force: Bool, dual: Bool, attempt: inout Attempt) throws {
        let uid = device.uid
        var plans = before.plans(channels: device.channels)
        // Each layer must independently cover the entire input. A mixed
        // channel plan still counts as a single layer.
        let native = plans.filter { $0.allSatisfy { $0.kind == .mute } }
        let gains = plans.filter { $0.allSatisfy { $0.kind == .volume } }
        let useBoth = dual && !native.isEmpty && !gains.isEmpty
        if useBoth {
            plans = native.flatMap { mutes in gains.map { mutes + $0 } }
        }
        if let working = attempt.confirmedPlan, let index = plans.firstIndex(of: working) {
            plans.remove(at: index)
            plans.insert(working, at: 0)
        }
        guard !plans.isEmpty else {
            throw Failure(before.failures.first ?? "No writable mute or volume covering all channels")
        }
        var reason = useBoth ? "Dual mute unconfirmed" : "Mute unconfirmed"
        for plan in plans {
            try capture(device, before, plan: plan)
            var rejected = false
            for key in plan where force || before.values[key] != key.silent {
                do {
                    try io.write(key.silent, to: key, on: device)
                    lastWrite[uid] = now
                } catch {
                    // A rejected mute must not prevent a gain write.
                    reason = error.localizedDescription
                    rejected = true
                }
            }
            if rejected { continue }
            let after = Reading(device, io: io)
            if plan.allSatisfy({ after.values[$0] == $0.silent }) {
                if dual && !useBoth && !before.failures.isEmpty { throw Failure("Dual mute unconfirmed") }
                if useBoth { dualMutedUIDs.insert(uid) }
                attempt.failedSince = nil
                attempt.confirmedPlan = plan
                return
            }
            // A successful set can be asynchronous. Give HAL time to publish
            // the change before attempting a different control.
            let start = attempt.failedSince ?? now
            attempt.failedSince = start
            if now - start < 0.2 {
                throw Failure(reason, awaitingReadback: after.failures.isEmpty && before.failures.isEmpty)
            }
        }
        throw Failure(reason)
    }

    private func applyOriginals(_ device: InputDevice, _ before: Reading, live: Bool,
                                now: TimeInterval, force: Bool) throws {
        var failures = [String]()
        // Restore gain before clearing a mute. Never manufacture nonzero gain.
        let entries = log.entries[device.uid] ?? []
        for entry in entries.sorted(by: { $0.control.kind == .volume && $1.control.kind == .mute }) {
            if live && !entry.used { continue }
            let key = entry.control
            let value = live && key.kind == .mute ? 0 : entry.value
            if before.values[key] == value && !(force && entry.used) { continue }
            guard before.writable.contains(key) else {
                if before.values[key] != value { failures.append("Cannot restore \(key.kind)") }
                continue
            }
            do {
                try io.write(value, to: key, on: device)
                lastWrite[device.uid] = now
            } catch {
                if before.values[key] != value { failures.append(error.localizedDescription) }
            }
        }
        if let first = failures.first { throw Failure(first) }
    }

    private func restore(_ device: InputDevice, _ before: Reading, now: TimeInterval, force: Bool) throws {
        let uid = device.uid
        guard let saved = log.entries[uid] else { return }
        try applyOriginals(device, before, live: false, now: now, force: force)
        let after = Reading(device, io: io)
        guard saved.allSatisfy({ after.values[$0.control] == $0.value }) else {
            throw Failure("Restore unconfirmed")
        }
        // Wait for a second audit after a write before dropping crash recovery.
        if let written = lastWrite[uid], now - written < 0.1 { return }
        try log.save(nil, uid: uid)
        lastWrite[uid] = nil
    }
}

private struct Failure: LocalizedError {
    let errorDescription: String?
    let awaitingReadback: Bool
    init(_ text: String, awaitingReadback: Bool = false) {
        errorDescription = text
        self.awaitingReadback = awaitingReadback
    }
}
