import Foundation
import HoldMicCore
import HoldMicAudio

public struct Snapshot: Equatable {
    public var target = Target.restore
    public var dualMuteUIDs: Set<String> = []
    public var dualMutedUIDs: Set<String> = []
    public var inventory = Inventory(devices: [])
    public var audio: AudioState = .idle
    public var awaitingReadback = false
    public var restoreIssues: [String] = []
    public var selection = Selection()
    public var deviceStates: [String: AudioState] = [:]
    public var pendingRestores = 0
    public init() {}
}

// All HAL and journal work is confined to one queue, independent of menu
// tracking, settings, and the event tap.
public final class AudioSession {
    private let queue = DispatchQueue(label: "HoldMic.audio", qos: .userInitiated)
    private let hardware: AudioHardware
    private let clock: () -> TimeInterval
    private let wait: (TimeInterval) -> Void
    private let automatic: Bool
    private let silencer: Silencer
    private var selection: Selection
    private var dualMuteUIDs: Set<String>
    private var target = Target.restore
    private var timer: DispatchSourceTimer?
    private let observe: (DispatchQueue, @escaping () -> Void) -> InventoryObserver
    private lazy var observer = observe(queue) { [weak self] in self?.scheduleAudit() }
    private var scheduled = false
    private var stopped = false
    private var last: Snapshot?
    private var publish: ((Snapshot) -> Void)?
    private let defaults: UserDefaults
    private let selectionKey = "controlledInputs"
    private let dualMuteKey = "dualMuteInputs"
    public let needsRecovery: Bool

    public init(folder: URL, defaults: UserDefaults = .standard,
                hardware: AudioHardware = Hardware(),
                observe: @escaping (DispatchQueue, @escaping () -> Void) -> InventoryObserver = InputObserver.init,
                clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                wait: @escaping (TimeInterval) -> Void = Thread.sleep(forTimeInterval:),
                automatic: Bool = true) throws {
        self.hardware = hardware
        self.clock = clock
        self.wait = wait
        self.automatic = automatic
        self.defaults = defaults
        // The old priority list contains unchosen system defaults. Never import it.
        selection = Selection(names: defaults.dictionary(forKey: selectionKey) as? [String: String] ?? [:])
        dualMuteUIDs = Set(defaults.stringArray(forKey: dualMuteKey) ?? []).intersection(selection.uids)
        silencer = try Silencer(io: hardware, recoveryFile: folder.appendingPathComponent("recovery.json"))
        needsRecovery = !silencer.pendingUIDs.isEmpty
        self.observe = observe
    }

    public func start(target: Target, publish: @escaping (Snapshot) -> Void) {
        queue.async { [self] in
            self.target = target
            self.publish = publish
            guard automatic else { audit(); return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(50))
            timer.setEventHandler { [weak self] in self?.audit() }
            timer.resume()
            self.timer = timer
            audit()
        }
    }

    public func set(_ newTarget: Target) {
        queue.async { [self] in
            guard !stopped else { return }
            target = newTarget
            audit()
        }
    }

    public func setControlled(_ uid: String, _ controlled: Bool) {
        queue.async { [self] in
            guard !stopped, let inventory = last?.inventory else { return }
            selection.set(uid, controlled: controlled, in: inventory)
            defaults.set(selection.names, forKey: selectionKey)
            if !controlled, dualMuteUIDs.remove(uid) != nil {
                defaults.set(dualMuteUIDs.sorted(), forKey: dualMuteKey)
            }
            audit()
        }
    }

    public func setDualMute(_ uid: String, _ enabled: Bool) {
        queue.async { [self] in
            guard !stopped, selection.uids.contains(uid) else { return }
            if enabled { dualMuteUIDs.insert(uid) } else { dualMuteUIDs.remove(uid) }
            defaults.set(dualMuteUIDs.sorted(), forKey: dualMuteKey)
            audit()
        }
    }

    private func scheduleAudit() {
        guard !scheduled && !stopped else { return }
        scheduled = true
        queue.asyncAfter(deadline: .now() + .milliseconds(12)) { [weak self] in
            self?.scheduled = false
            self?.audit()
        }
    }

    func synchronize(rescan: Bool = false) {
        queue.sync { if rescan { audit() } }
    }

    private func audit() {
        guard !stopped else { return }
        var result = Snapshot()
        let inputs = hardware.inventory()
        let selected = target == .restore ? [] : selection.uids
        observer.watch(inputs, selectedUIDs: selected)
        result.inventory = inputs
        result.selection = selection
        result.target = target
        result.dualMuteUIDs = dualMuteUIDs
        result.audio = silencer.reconcile(inputs, selectedUIDs: selected, target: target, dualMuteUIDs: dualMuteUIDs, now: clock())
        result.awaitingReadback = silencer.awaitingReadback
        result.dualMutedUIDs = silencer.dualMutedUIDs
        result.deviceStates = silencer.deviceStates
        if target != .restore { result.restoreIssues = silencer.restoreIssues }
        result.pendingRestores = silencer.pendingUIDs.subtracting(selected).count
        guard last != result else { return }
        last = result
        if let publish { DispatchQueue.main.async { [result] in publish(result) } }
    }

    public func stopAndRestore() {
        queue.sync {
            stopped = true
            timer?.cancel()
            publish = nil
            // HAL writes can settle after the initial read. Keep unresolved
            // entries on disk, including devices that are no longer attached.
            for attempt in 0..<8 {
                let inputs = hardware.inventory()
                _ = silencer.reconcile(inputs, selectedUIDs: [], target: .restore, now: clock())
                if silencer.pendingUIDs.isDisjoint(with: inputs.devices.map(\.uid)) && inputs.issues.isEmpty { break }
                if attempt < 7 { wait(0.08) }
            }
        }
    }
}
