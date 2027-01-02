import Foundation

public enum Target: Sendable { case muted, blocked, live, restore }
public enum AudioState: Equatable, Sendable {
    case muted, live, mixed, disabled, idle, noDevice, error([String])
}

// Serialized by the owner. Hardware notifications, periodic audits and user
// actions all use this same reconciliation path.
public final class Silencer {
    private let controller: MicrophoneController
    private let log: RecoveryLog
    private typealias Attempt = MicrophoneController.Attempt
    private var active: [String: Attempt] = [:]
    public private(set) var deviceStates: [String: AudioState] = [:]
    // Presentation hint only. The audio result remains an error until verified.
    public private(set) var awaitingReadback = false
    public private(set) var pendingReadbacks: Set<String> = []
    public var dualMutedUIDs: Set<String> { controller.dualMutedUIDs }
    public var recoveryWarnings: [String] { controller.recoveryWarnings.values.sorted() }
    public var pendingUIDs: Set<String> { Set(log.entries.keys) }
    public private(set) var restoreIssues: [String] = []

    public convenience init(io: ControlIO, recoveryFile: URL) throws {
        try self.init(io: io, log: RecoveryLog(url: recoveryFile))
    }

    public init(io: ControlIO, log: RecoveryLog) {
        self.log = log
        controller = MicrophoneController(io: io, log: log)
    }

    // Core Audio can reuse object IDs after its service restarts.
    package func invalidateConnections() {
        active.removeAll()
    }

    public func restore(_ device: InputDevice, now: TimeInterval) throws {
        let prior = active.removeValue(forKey: device.uid)
        try controller.restore(device, now: now, force: prior != nil)
    }

    public func reconcile(_ inventory: Inventory, selectedUIDs: Set<String>, target: Target,
                          dualMuteUIDs: Set<String> = [],
                          now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> AudioState {
        let wanted: Set<String> = target == .restore ? [] : selectedUIDs
        return reconcile(inventory, targets: Dictionary(uniqueKeysWithValues: wanted.map { ($0, target) }),
                         restoring: pendingUIDs.subtracting(wanted), disabled: target == .restore,
                         dualMuteUIDs: dualMuteUIDs, now: now)
    }

    /// By default, all targeted inputs count towards the group.
    public func reconcile(_ inventory: Inventory, targets: [String: Target], restoring: Set<String>,
                          disabled: Bool, dualMuteUIDs: Set<String>, now: TimeInterval,
                          mayOpen: (InputDevice) -> Bool = { _ in true }) -> AudioState {
        reconcile(inventory, targets: targets, selectedUIDs: Set(targets.keys), restoring: restoring,
                  disabled: disabled, dualMuteUIDs: dualMuteUIDs, now: now, mayOpen: mayOpen)
    }

    /// The session can also target waiting inputs outside the selected group.
    public func reconcile(_ inventory: Inventory, targets: [String: Target], selectedUIDs: Set<String>,
                          restoring: Set<String>, disabled: Bool, dualMuteUIDs: Set<String>, now: TimeInterval,
                          mayOpen: (InputDevice) -> Bool = { _ in true }) -> AudioState {
        var next: [String: Attempt] = [:]
        var failures: [String] = []
        pendingReadbacks.removeAll()
        awaitingReadback = false
        deviceStates = [:]
        controller.beginAudit()
        restoreIssues = []

        // One failing input must not prevent the others from being muted.
        for device in inventory.devices {
            let uid = device.uid
            guard let target = targets[uid], target != .restore else { continue }
            var attempt = Attempt(object: device.object, channels: device.channels, target: target)
            do {
                deviceStates[uid] = try controller.apply(device, target: target, dualMuteUIDs: dualMuteUIDs,
                                                         prior: active[uid], attempt: &attempt, now: now,
                                                         mayOpen: mayOpen)
            } catch {
                if (error as? ControlFailure)?.awaitingReadback == true { pendingReadbacks.insert(uid) }
                let reason = "\(device.name) — \(error.localizedDescription)"
                failures.append(reason)
                deviceStates[uid] = .error([reason])
            }
            next[uid] = attempt
        }

        // Disconnected devices keep their journal entries until they return.
        for device in inventory.devices where restoring.contains(device.uid) && targets[device.uid] == nil {
            do {
                try controller.restore(device, now: now, force: active[device.uid] != nil)
            } catch { restoreIssues.append("\(device.name) — \(error.localizedDescription)") }
        }
        active = next
        if disabled {
            let errors = inventory.issues + restoreIssues + failures
            return errors.isEmpty ? .disabled : .error(errors)
        }
        // An incomplete scan cannot confirm that a missing mic is disconnected.
        if next.count < targets.count { failures += inventory.issues }
        if !failures.isEmpty {
            awaitingReadback = pendingReadbacks.count == failures.count && restoreIssues.isEmpty
                && (!targets.values.contains(.live) || pendingReadbacks.count == next.count)
            return .error(failures)
        }
        // Waiting inputs can cause errors but cannot confirm the group's state.
        let group = selectedUIDs.compactMap { deviceStates[$0] }
        if group.isEmpty { return selectedUIDs.isEmpty ? .idle : .noDevice }
        if group.contains(.live) {
            return group.contains(.muted) ? .mixed : .live
        }
        return .muted
    }
}
