import Foundation
import os
import HoldMicCore
import HoldMicAudio

public struct Snapshot: Equatable, Sendable {
    public var target = Target.restore
    public var controlAllInputs = false
    public var globalDualMute = false
    // Saved per-mic choices survive the global override.
    public var dualMuteUIDs: Set<String> = []
    public var dualMutedUIDs: Set<String> = []
    public var inventory = Inventory(devices: [])
    public var audio: AudioState = .idle
    public var awaitingReadback = false
    public var restoreIssues: [String] = []
    public var recoveryWarnings: [String] = []
    public var selection = Selection()
    public var deviceStates: [String: AudioState] = [:]
    var watchdogSession: UUID?
    var needsMuteBeforeLive = false
    public var requestID: UInt64 = 0
    public var connections: [String: UUID] = [:]
    public var waiting: Set<String> = []
    public var pendingRestores: Int { waiting.count }
    public var controlledInputs: [InputDevice] {
        inventory.devices.filter { selection.names[$0.uid] != nil }
    }
    public var hasLiveInput: Bool { deviceStates.values.contains(.live) }
    public var allSelectedMicrophonesMuted: Bool {
        audio == .muted && !selection.names.isEmpty &&
            selection.names.keys.allSatisfy { deviceStates[$0] == .muted }
    }
    public var mixedSummary: String? {
        let group = selection.uids.compactMap { deviceStates[$0] }
        let live = group.filter { $0 == .live }.count
        let muted = group.filter { $0 == .muted }.count
        guard live > 0 && muted > 0 else { return nil }
        return "\(live) \(Indicator.live.rawValue) · \(muted) \(Indicator.muted.rawValue)"
    }
    public init() {}
}

// Keep interruption and command counters independent of the writer. They
// must remain accessible even while a device is blocking a HAL call.
private struct Commands: Sendable {
    var generation: UInt64 = 0
    var interruption: UInt64 = 0
}

public final class AudioSession: Sendable {
    private let worker: SerialWorker<AudioWriter>
    private let commands: OSAllocatedUnfairLock<Commands>
    public let needsRecovery: Bool
    public let privacyRecovered: Bool

    enum Deselection: Equatable, Sendable {
        case input(String)
        case automaticInputs
        case leavePrivacy
    }

    public init(folder: URL, defaults: UserDefaults = .standard,
                hardware: AudioHardware = Hardware(),
                observe: @escaping (DispatchQueue, @escaping () -> Void) -> InventoryObserver = InputObserver.init,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
                automatic: Bool = true) throws {
        let commands = OSAllocatedUnfairLock(initialState: Commands())
        self.commands = commands
        let worker = try SerialWorker(label: "HoldMic.audio", qos: .userInitiated, load: { worker in
            try AudioWriter(worker: worker, folder: folder, defaults: defaults, hardware: hardware, observe: observe,
                            clock: clock, wait: wait, automatic: automatic, commands: commands)
        })
        self.worker = worker
        (needsRecovery, privacyRecovered) = worker.wait { ($0.needsRecovery, $0.privacyRecovered) }
    }

    public func start(target: Target, watchdog: WatchdogController? = nil, publish: @escaping (Snapshot) -> Void) {
        let delivery = MainDelivery<Snapshot>.notify(publish)
        worker.async { [worker] in
            $0.start(target: target, watchdog: watchdog, publish: delivery, worker: worker)
        }
    }

    private func invalidateAdmission(interrupt: Bool = false) -> Commands {
        commands.withLock {
            if interrupt { $0.interruption &+= 1 }
            $0.generation &+= 1
            return $0
        }
    }

    func interruptPendingOpens() {
        commands.withLock { $0.interruption &+= 1 }
    }

    public func set(_ newTarget: Target, connections: [String: UUID] = [:], requestID: UInt64 = 0) {
        let command = invalidateAdmission(interrupt: newTarget == .blocked)
        worker.async { $0.set(newTarget, connections: connections, requestID: requestID, command: command) }
    }

    func enablePrivacy(requestID: UInt64, onLive: @escaping ([InputDevice]) -> Void) {
        let generation = invalidateAdmission().generation
        let delivery = MainDelivery<[InputDevice]>.notify(onLive)
        worker.async { $0.enablePrivacy(requestID: requestID, onLive: delivery, generation: generation) }
    }

    public func continueRecovery() { worker.async { $0.continueRecovery() } }

    public func setControlled(_ uid: String, _ controlled: Bool) {
        let generation = invalidateAdmission().generation
        worker.async { $0.setControlled(uid, controlled, generation: generation) }
    }

    func controlAllInputs() {
        let generation = invalidateAdmission().generation
        worker.async { $0.controlAllInputs(generation: generation) }
    }

    public func setGlobalDualMute(_ enabled: Bool) {
        worker.async { $0.setGlobalDualMute(enabled) }
    }

    public func setDualMute(_ uid: String, _ enabled: Bool) {
        worker.async { $0.setDualMute(uid, enabled) }
    }

    func synchronize(rescan: Bool = false) {
        worker.wait { if rescan { $0.audit() } }
    }

    func prepareDeselect(_ change: Deselection) -> [InputDevice]? {
        let generation = invalidateAdmission().generation
        return worker.wait { $0.prepareDeselect(change, generation: generation) }
    }

    func finishDeselect(_ change: Deselection, confirmed: [InputDevice]?) {
        worker.async { $0.finishDeselect(change, confirmed: confirmed) }
    }

    func restoreWaiting(_ device: InputDevice) {
        worker.async { $0.restoreWaiting(device) }
    }

    func disableAndRestore(requestID: UInt64) {
        let generation = invalidateAdmission(interrupt: true).generation
        worker.async { $0.disableAndRestore(requestID: requestID, generation: generation) }
    }

    public func stopAndRestore() { stop(reason: .userQuit) }

    public func stop(reason: TerminationReason) {
        let generation = invalidateAdmission(interrupt: true).generation
        worker.wait { $0.stop(reason: reason, generation: generation) }
    }
}

// All HAL and journal work is confined to one queue, independent of menu
// tracking, settings, and the event tap.
private final class AudioWriter {
    typealias Deselection = AudioSession.Deselection
    private let commands: OSAllocatedUnfairLock<Commands>
    private let hardware: AudioHardware
    private let clock: () -> TimeInterval
    private let wait: (TimeInterval) -> Void
    private let automatic: Bool
    private let silencer: Silencer
    private let log: RecoveryLog
    private var sessionID = UUID()
    private var privacy: Bool
    private var keepingPrivacyLive = false
    private var watchdog: WatchdogController?
    let privacyRecovered: Bool
    private var grants = LiveAuthorization()
    private var pendingJoins: Set<UUID> = []
    private var requestID: UInt64 = 0
    private var recovering = false
    private var blocked: Bool
    private var issues: [String] = []
    private var prepared: (change: Deselection, connections: [String: UUID])?
    private var appliedGeneration: UInt64 = 0
    private var manualSelection: Selection
    // The override grows as devices arrive. Only manualSelection is saved as controlledInputs.
    private var allInputs: Selection?
    private var selection: Selection { allInputs ?? manualSelection }
    private var normalDualMute: Bool
    private var globalDualMute: Bool { privacy || normalDualMute }
    private var dualMuteUIDs: Set<String>
    private var effectiveDualMuteUIDs: Set<String> { globalDualMute ? selection.uids : dualMuteUIDs }
    private var target = Target.restore
    private var timer: DispatchSourceTimer?
    private let makeObserver: () -> InventoryObserver
    private lazy var observer = makeObserver()
    private var stopped = false
    private var last: Snapshot?
    private var publish = MainDelivery<Snapshot>.inactive
    private let defaults: UserDefaults
    private let selectionKey = "controlledInputs"
    private let controlAllKey = "controlAllInputs"
    private let globalDualMuteKey = "globalDualMute"
    private let dualMuteKey = "dualMuteInputs"
    let needsRecovery: Bool

    init(worker: SerialWorker<AudioWriter>, folder: URL, defaults: UserDefaults, hardware: AudioHardware,
         observe: @escaping (DispatchQueue, @escaping () -> Void) -> InventoryObserver,
         clock: @escaping () -> TimeInterval, wait: @escaping (TimeInterval) -> Void,
         automatic: Bool, commands: OSAllocatedUnfairLock<Commands>) throws {
        self.commands = commands
        self.hardware = hardware
        self.clock = clock
        self.wait = wait
        self.automatic = automatic
        self.defaults = defaults
        // The old priority list contains unchosen system defaults. Never import it.
        manualSelection = Selection(names: defaults.dictionary(forKey: selectionKey) as? [String: String] ?? [:])
        normalDualMute = defaults.bool(forKey: globalDualMuteKey)
        privacy = defaults.bool(forKey: "privacyEnabled")
        dualMuteUIDs = Set(defaults.stringArray(forKey: dualMuteKey) ?? []).intersection(manualSelection.uids)
        var settings = Journal()
        settings.selectedUIDs = manualSelection.uids
        settings.dualMuteUIDs = privacy || normalDualMute ? settings.selectedUIDs : dualMuteUIDs
        settings.enabled = !defaults.bool(forKey: "disabled")
        settings.blocked = defaults.bool(forKey: "blocked")
        settings.privacyEnabled = privacy
        log = try RecoveryLog(url: folder.appendingPathComponent("recovery.json"), migration: settings)
        if privacy || defaults.bool(forKey: controlAllKey) {
            // Preserve ownership after an interruption even if a mic is still offline.
            var names = manualSelection.names
            for (uid, device) in log.journal.devices where device.disposition == .controlled && names[uid] == nil {
                names[uid] = uid
            }
            allInputs = Selection(names: names)
        }
        blocked = settings.blocked || log.journal.blocked
        if blocked { defaults.set(true, forKey: "blocked") }
        let interrupted = settings.enabled && ProtectionPolicy.interrupted(log.journal)
        needsRecovery = interrupted && !privacy
        privacyRecovered = interrupted && privacy
        recovering = needsRecovery
        silencer = Silencer(io: hardware, log: log)
        let queue = worker.queue
        let onChange = Self.changeHandler(for: worker)
        makeObserver = { observe(queue, onChange) }
    }

    // Coalesce notifications without taking the writer lock in a listener.
    // An injected observer may notify synchronously during watch.
    private static func changeHandler(for worker: SerialWorker<AudioWriter>) -> @Sendable () -> Void {
        let scheduled = OSAllocatedUnfairLock(initialState: false)
        return { [weak worker] in
            let pending = scheduled.withLock { flag in
                defer { flag = true }
                return flag
            }
            guard !pending else { return }
            worker?.queue.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak worker] in
                scheduled.withLock { $0 = false }
                worker?.perform { $0.audit() }
            }
        }
    }

    func start(target: Target, watchdog: WatchdogController?, publish: MainDelivery<Snapshot>,
               worker: SerialWorker<AudioWriter>) {
        guard !stopped else { return }
        self.watchdog = watchdog
        self.target = target == .live ? .muted : target
        if let observer = observer as? InputObserver {
            // InputObserver registers its restart block on this same queue.
            observer.onRestart = { [weak worker] in
                worker?.perform {
                    $0.grants = LiveAuthorization()
                    $0.silencer.invalidateConnections()
                }
            }
        }
        self.publish = publish
        guard automatic else { audit(); return }
        let timer = DispatchSource.makeTimerSource(queue: worker.queue)
        timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(50))
        timer.setEventHandler { [weak worker] in worker?.perform { $0.audit() } }
        timer.resume()
        self.timer = timer
        audit()
    }

    func set(_ newTarget: Target, connections: [String: UUID], requestID: UInt64, command: Commands) {
        appliedGeneration = command.generation
        guard !stopped, newTarget != .restore else { return }
        self.requestID = requestID
        if newTarget == .live {
            guard !blocked, !recovering, prepared == nil else { return }
            if keepingPrivacyLive { audit(); return }
        }
        if target == .restore { sessionID = UUID() }
        if newTarget == .blocked { blocked = true }
        if newTarget == .muted, target == .blocked { blocked = false }
        target = newTarget
        grants.clear()
        audit(open: newTarget == .live ? connections : nil, epoch: command.interruption)
    }

    func enablePrivacy(requestID: UInt64, onLive: MainDelivery<[InputDevice]>, generation: UInt64) {
        appliedGeneration = generation
        guard !stopped, !privacy, !recovering, prepared == nil else { return }
        self.requestID = requestID
        privacy = true
        sessionID = UUID()
        // The warning can keep only connections that were already confirmed unmuted.
        for uid in grants.live where last?.deviceStates[uid] != .live { grants.revoke(uid) }
        keepingPrivacyLive = !grants.live.isEmpty
        if allInputs == nil { allInputs = manualSelection }
        grants.cancelReconnect()
        audit()
        // The main thread may still be waiting for a queued open or mute.
        guard let last else { return }
        let live = last.inventory.devices.filter { last.deviceStates[$0.uid] == .live }
        if !live.isEmpty { onLive.post(live) }
    }

    func continueRecovery() {
        guard !stopped else { return }
        recovering = false
        audit()
    }

    func setControlled(_ uid: String, _ controlled: Bool, generation: UInt64) {
        appliedGeneration = generation
        guard !stopped, !recovering, allInputs == nil, let inventory = last?.inventory else { return }
        guard controlled || !inventory.devices.contains(where: { $0.uid == uid }) else { return }
        manualSelection.set(uid, controlled: controlled, in: inventory)
        if controlled, target == .live {
            target = .muted
            grants.clear()
        }
        saveSelection()
        audit()
    }

    private func saveSelection() {
        defaults.set(manualSelection.names, forKey: selectionKey)
        dualMuteUIDs.formIntersection(manualSelection.uids)
        defaults.set(dualMuteUIDs.sorted(), forKey: dualMuteKey)
    }

    func controlAllInputs(generation: UInt64) {
        appliedGeneration = generation
        guard !stopped, !recovering, !privacy, prepared == nil, allInputs == nil else { return }
        allInputs = manualSelection
        defaults.set(true, forKey: controlAllKey)
        if target == .live { target = .muted; grants.clear() }
        audit()
    }

    func setGlobalDualMute(_ enabled: Bool) {
        guard !stopped, !privacy, normalDualMute != enabled else { return }
        normalDualMute = enabled
        defaults.set(enabled, forKey: globalDualMuteKey)
        audit()
    }

    func setDualMute(_ uid: String, _ enabled: Bool) {
        guard !stopped, allInputs == nil, !globalDualMute, manualSelection.uids.contains(uid) else { return }
        if enabled { dualMuteUIDs.insert(uid) } else { dualMuteUIDs.remove(uid) }
        defaults.set(dualMuteUIDs.sorted(), forKey: dualMuteKey)
        audit()
    }

    private func persist(_ lifecycle: Lifecycle, reason: TerminationReason? = nil,
                         restore: Set<String> = []) throws {
        let enabled = target != .restore
        if (!enabled || selection.uids.isEmpty) && log.journal.generation == 0 && log.journal.devices.isEmpty { return }
        try log.update { journal in
            let sameSession = journal.sessionID == sessionID
            journal.sessionID = sessionID
            journal.selectedUIDs = selection.uids
            journal.dualMuteUIDs = effectiveDualMuteUIDs
            journal.enabled = enabled
            journal.privacyEnabled = privacy
            journal.blocked = blocked
            journal.lifecycle = lifecycle == .active && selection.uids.isEmpty ? .inactive : lifecycle
            if enabled || reason != nil || !sameSession { journal.terminationReason = reason }
            for uid in journal.devices.keys {
                if restore.contains(uid) {
                    journal.devices[uid]?.disposition = .pendingRestore
                } else if !enabled || !selection.uids.contains(uid) || journal.devices[uid]?.disposition == .pendingRestore {
                    journal.devices[uid]?.disposition = .awaitingUserRestore
                }
            }
        }
    }

    private var lifecycle: Lifecycle {
        target == .restore ? .inactive : (recovering ? .recovering : .active)
    }

    private func reconcile(_ inputs: Inventory, owned: Set<String>, arrivals: Set<String>,
                           epoch: UInt64?, generation: UInt64) -> AudioState {
        var targets = Dictionary(uniqueKeysWithValues: owned.map {
            ($0, target == .blocked ? Target.blocked : (grants.live.contains($0) ? .live : .muted))
        })
        func apply(mayOpen: (InputDevice) -> Bool = { _ in true }) -> AudioState {
            silencer.reconcile(inputs, targets: targets, selectedUIDs: selection.uids, restoring: [],
                               disabled: target == .restore, dualMuteUIDs: effectiveDualMuteUIDs,
                               now: clock(), mayOpen: mayOpen)
        }
        let state = apply { _ in
            guard let epoch else { return true }
            return self.commands.withLock { $0.interruption == epoch }
        }
        // A successful set can precede its readback. Keep only those tokens
        // for the next audit. Rejection or a new command ends admission.
        pendingJoins.removeAll()
        guard target == .live, !keepingPrivacyLive, !recovering, prepared == nil else { return state }
        let verified = silencer.deviceStates
        let candidates: [InputDevice]
        if allInputs != nil {
            pendingJoins = Set(arrivals.intersection(silencer.pendingReadbacks).compactMap { grants.connections[$0] })
            candidates = inputs.devices.filter { arrivals.contains($0.uid) && verified[$0.uid] == .muted }
        } else if let input = grants.eligibleDefault(in: inputs, states: verified, now: clock()) {
            candidates = [input]
        } else {
            return state
        }
        guard !candidates.isEmpty, verified.values.contains(.live) else { return state }

        // Verify the new connection first. Recheck its identity, a surviving
        // unmuted input and any intervening command before each opening write.
        for candidate in candidates { targets[candidate.uid] = .live }
        var admitted = Set<String>()
        let joined = apply { device in
            let current = self.hardware.inventory()
            let eligible: Bool
            if self.allInputs != nil {
                eligible = current.devices.contains(device) && current.devices.contains {
                    verified[$0.uid] == .live && inputs.devices.contains($0)
                }
            } else {
                eligible = current.devices == inputs.devices &&
                    self.grants.eligibleDefault(in: current, states: verified, now: self.clock()) == device
            }
            guard eligible, self.commands.withLock({ $0.generation == generation }) else {
                admitted.remove(device.uid)
                return false
            }
            admitted.insert(device.uid)
            return true
        }
        for candidate in candidates {
            if admitted.contains(candidate.uid) { grants.admit(candidate) }
            else { targets[candidate.uid] = .muted }
        }
        return admitted.count == candidates.count ? joined : apply()
    }

    func audit(open: [String: UUID]? = nil, epoch: UInt64? = nil, ending: TerminationReason? = nil) {
        guard !stopped else { return }
        let generation = appliedGeneration
        var result = Snapshot()
        let inputs = hardware.inventory()
        allInputs?.includeControllableInputs(in: inputs)
        let selected = target == .restore ? [] : selection.uids
        result.inventory = inputs
        result.controlAllInputs = allInputs != nil
        result.selection = selection
        result.requestID = requestID
        result.globalDualMute = globalDualMute
        result.dualMuteUIDs = dualMuteUIDs
        result.restoreIssues = issues
        // The helper cannot act on devices waiting for explicit restoration.
        let protect = ProtectionPolicy.shouldRunWatchdog(privacy: privacy, enabled: target != .restore,
                                                         selected: selected.subtracting(log.journal.waiting))
        do {
            // A system termination is not a decision about an interrupted session.
            let phase = ending != nil && !recovering ? Lifecycle.preservingMute : lifecycle
            try persist(phase, reason: ending)
            if ending == nil {
                result.watchdogSession = protect ? sessionID : nil
                watchdog?.protect(result.watchdogSession)
            }
            let waiting = log.journal.waiting
            let eligible = selected.subtracting(waiting)
            observer.watch(inputs, selectedUIDs: selected.union(waiting))
            let previous = grants.connections
            grants.observe(inputs, eligible: eligible, now: clock())
            let arrivals = Set(grants.connections.compactMap { uid, token in
                previous[uid] != token || (open == nil && pendingJoins.contains(token)) ? uid : nil
            })
            if allInputs != nil { grants.cancelReconnect() }
            if let open {
                let members = manualSelection.uids.union(open.keys).intersection(eligible)
                grants.open(open, selected: members)
            }
            if target == .live && grants.live.isEmpty { target = .muted }
            result.audio = reconcile(inputs, owned: selected.union(waiting), arrivals: arrivals,
                                     epoch: epoch, generation: generation)
            result.awaitingReadback = silencer.awaitingReadback
            result.dualMutedUIDs = silencer.dualMutedUIDs
            result.deviceStates = silencer.deviceStates
            try log.recordReadback(result.deviceStates)
            // A connection token may identify a device for deselection before
            // it is safe to offer that token to a shortcut or the Unmute command.
            result.connections = grants.connections.filter {
                grants.live.contains($0.key) || result.deviceStates[$0.key] == .muted
            }
        } catch JournalError.load {
            // Even emergency mute is forbidden when the journal is untrusted.
            result.watchdogSession = nil
            watchdog?.protect(nil)
            grants.clear()
            if target == .live { target = .muted }
            result.connections = [:]
            result.deviceStates = [:]
            result.dualMutedUIDs = []
            result.awaitingReadback = false
            result.audio = .error([JournalError.load.localizedDescription])
        } catch {
            if !protect { watchdog?.protect(nil) }
            grants.clear()
            if target == .live { target = .muted }
            // A readback commit can fail after an open. Reassert mute using
            // only controls whose originals are already durable.
            let owned = selected.union(log.journal.waiting).intersection(silencer.pendingUIDs)
            let safe = Dictionary(uniqueKeysWithValues: owned.map { ($0, blocked ? Target.blocked : .muted) })
            _ = silencer.reconcile(inputs, targets: safe, selectedUIDs: selected, restoring: [],
                                   disabled: target == .restore, dualMuteUIDs: effectiveDualMuteUIDs, now: clock())
            result.deviceStates = silencer.deviceStates
            result.audio = .error([error.localizedDescription])
        }
        if !privacy || target != .live { keepingPrivacyLive = false }
        result.needsMuteBeforeLive = keepingPrivacyLive
        result.target = target
        if result.audio == .disabled && !issues.isEmpty { result.audio = .error(issues) }
        result.recoveryWarnings = silencer.recoveryWarnings
        result.waiting = log.journal.waiting
        guard last != result else { return }
        last = result
        publish.post(result)
    }

    /// Mute the inputs being removed before asking. Only these connected
    /// devices can be restored, even if the inventory changes during the alert.
    func prepareDeselect(_ change: Deselection, generation: UInt64) -> [InputDevice]? {
        appliedGeneration = generation
        guard !stopped, !recovering, prepared == nil else { return nil }
        let removing: Set<String>
        switch change {
        case .input(let uid):
            guard allInputs == nil, manualSelection.uids.contains(uid), !log.journal.waiting.contains(uid) else { return nil }
            removing = [uid]
        case .automaticInputs:
            guard !privacy, let allInputs else { return nil }
            removing = allInputs.uids.subtracting(manualSelection.uids)
        case .leavePrivacy:
            guard privacy, target != .blocked, let allInputs else { return nil }
            removing = defaults.bool(forKey: controlAllKey) ? [] : allInputs.uids.subtracting(manualSelection.uids)
        }
        prepared = (change, [:])
        for uid in removing { grants.revoke(uid) }
        audit()
        guard target != .restore else { return [] }
        guard let last else { prepared = nil; return nil }
        // Check every connected mic being released, even when a failed
        // first read left it without a journal entry. Waiting mics stay put.
        let connected = last.inventory.devices.filter {
            removing.contains($0.uid) && !last.waiting.contains($0.uid)
        }
        guard connected.allSatisfy({
            last.deviceStates[$0.uid] == .muted && log.journal.devices[$0.uid]?.disposition == .controlled
        }) else {
            prepared = nil
            return nil
        }
        prepared?.connections = grants.connections
        return connected
    }

    func finishDeselect(_ change: Deselection, confirmed: [InputDevice]?) {
        guard !stopped, let pending = prepared, pending.change == change else { return }
        prepared = nil
        guard !recovering, let confirmed else { audit(); return }
        switch change {
        case .input(let uid):
            manualSelection.set(uid, controlled: false, in: last?.inventory ?? Inventory(devices: []))
            saveSelection()
        case .automaticInputs:
            allInputs = nil
            defaults.set(false, forKey: controlAllKey)
        case .leavePrivacy:
            guard target != .blocked else { audit(); return }
            privacy = false
            grants.cancelReconnect()
            if !defaults.bool(forKey: controlAllKey) { allInputs = nil }
        }
        // A mic can reconnect with the same Core Audio object during the alert.
        let connected = confirmed.filter { device in
            guard let token = pending.connections[device.uid] else { return false }
            return grants.connections[device.uid] == token
        }
        if !connected.isEmpty { restoreDevices(connected, reason: nil) }
        audit()
    }

    func restoreWaiting(_ device: InputDevice) {
        guard !stopped, !recovering, target != .blocked, log.journal.waiting.contains(device.uid) else { return }
        if target != .restore {
            guard allInputs == nil else { return }
            manualSelection.set(device.uid, controlled: false, in: last?.inventory ?? Inventory(devices: []))
            saveSelection()
        }
        restoreDevices([device], reason: nil)
        audit()
    }

    // Authority to restore expires on disconnect or identity change. A failed
    // or interrupted restore always needs a new user decision on reconnect.
    private func restoreDevices(_ devices: [InputDevice], reason: TerminationReason?) {
        var remaining = Dictionary(uniqueKeysWithValues: devices.filter {
            log.journal.devices[$0.uid] != nil
        }.map { ($0.uid, $0) })
        issues = []
        do {
            try persist(reason == nil ? lifecycle : .restoring, reason: reason, restore: Set(remaining.keys))
            if reason != nil || selection.uids.isEmpty { watchdog?.disarm() }
            for attempt in 0..<8 where !remaining.isEmpty {
                let current = hardware.inventory()
                for (uid, device) in remaining {
                    guard current.devices.contains(where: {
                        $0.uid == uid && $0.object == device.object && $0.channels == device.channels
                    }) else {
                        remaining[uid] = nil
                        continue
                    }
                    do {
                        try silencer.restore(device, now: clock())
                        if !silencer.pendingUIDs.contains(uid) { remaining[uid] = nil }
                    } catch {
                        if attempt == 7 { issues.append("\(device.name) — \(error.localizedDescription)") }
                    }
                }
                if !remaining.isEmpty && attempt < 7 { wait(0.08) }
            }
            try persist(reason == nil ? lifecycle : .completed, reason: reason)
        } catch { issues.append(error.localizedDescription) }
    }

    func disableAndRestore(requestID: UInt64, generation: UInt64) {
        appliedGeneration = generation
        guard !stopped else { return }
        self.requestID = requestID
        recovering = false
        grants.clear()
        target = .restore
        restoreDevices(hardware.inventory().devices, reason: .userDisable)
        audit()
    }

    func stop(reason: TerminationReason, generation: UInt64) {
        appliedGeneration = generation
        guard !stopped else { return }
        timer?.cancel()
        publish = .inactive
        grants.clear()
        let enabled = target != .restore
        let restore = ProtectionPolicy.shouldRestore(reason, blocked: enabled && blocked,
                                                     recovering: recovering, privacy: privacy)
        if restore && (enabled || reason.explicitRestore) {
            let devices = hardware.inventory().devices.filter {
                reason.explicitRestore || log.journal.devices[$0.uid]?.disposition == .controlled
            }
            target = .restore
            restoreDevices(devices, reason: reason)
        } else {
            if enabled { target = blocked ? .blocked : .muted }
            for attempt in 0..<8 {
                audit(ending: reason)
                guard case .error = last?.audio, attempt < 7 else { break }
                wait(0.08)
            }
        }
        watchdog?.disarm()
        stopped = true
    }
}
