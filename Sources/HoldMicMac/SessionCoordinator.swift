import AppKit
import HoldMicCore

/// Main-run-loop commands and snapshots. Only AudioSession touches the HAL.
public final class SessionCoordinator: ObservableObject {
    private let audio: AudioSession
    private let keys: ShortcutSource
    private let watchdog: WatchdogController
    private var protectionStart: UInt64 = 0
    private var watchdogReport: (session: UUID?, status: WatchdogStatus) = (nil, .off)
    @Published public private(set) var watchdogStatus = WatchdogStatus.off
    @Published public private(set) var privacyEnabled: Bool
    public var privacyRecovered: Bool { audio.privacyRecovered }
    private let defaults: UserDefaults
    private let clock: () -> TimeInterval
    private var timer: Timer?
    private var nextSessionCheck: TimeInterval = 0
    private var nextPermissionCheck: TimeInterval = 0
    private var now: TimeInterval { clock() }

    @Published public private(set) var machine: TalkMachine
    @Published public private(set) var snapshot = Snapshot()
    @Published public private(set) var presentation = MicrophonePresentation()
    @Published public private(set) var listening = false
    @Published public private(set) var registered = false
    @Published public private(set) var shortcutIssue: String?
    @Published public private(set) var shortcut = Shortcut.rightOption
    @Published public private(set) var onlyWhenAlone = true
    @Published public var delay: TimeInterval = 0.15 {
        didSet { defaults.set(delay, forKey: "releaseDelay") }
    }
    public var changed: () -> Void = {}
    @Published public private(set) var recovering: Bool
    private var requestID: UInt64 = 0
    private var pressConnections: [String: UUID] = [:]
    private var confirming = false
    private var stopped = false

    public var indicator: Indicator {
        if machine.intent == .standby && !listening && !registered && !shortcut.canPoll && snapshot.audio == .muted { return .error }
        if snapshot.hasLiveInput { return .live }
        return presentation.indicator
    }
    public var enabled: Bool { machine.intent != .disabled }
    // Privacy can expand an existing Live group. Keep the new inputs muted
    // through repeated Go Live commands and shortcut presses until a mute.
    public var needsMuteBeforeLive: Bool {
        privacyEnabled && machine.target == .live &&
            (snapshot.requestID < protectionStart || snapshot.needsMuteBeforeLive)
    }
    public var shortcutStatus: String {
        if !enabled { return "Disabled" }
        if machine.intent == .blocked {
            return indicator == .blocked
                ? "Blocked · Unblock to use the shortcut"
                : "Shortcut locked · Choose Unblock to use it"
        }
        if keys.paused { return "Recording a new shortcut" }
        if let shortcutIssue { return shortcutIssue }
        if machine.pressedAt != nil { return "\(shortcut.label) held" }
        if registered { return "\(shortcut.label) registered with macOS" }
        if !listening {
            return shortcut.canPoll ? "Checking \(shortcut.label) · Limited access" : "Shortcut unavailable"
        }
        return "Waiting for \(shortcut.label)"
    }

    public init(folder: URL, defaults: UserDefaults = .standard, session: AudioSession? = nil,
         keys: ShortcutSource = GlobalKeys(), clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         automatic: Bool = true, watchdog: WatchdogController? = nil) throws {
        self.defaults = defaults
        self.watchdog = watchdog ?? WatchdogController(folder: folder)
        privacyEnabled = defaults.bool(forKey: "privacyEnabled")
        self.clock = clock
        self.keys = keys
        audio = try session ?? AudioSession(folder: folder, defaults: defaults)
        recovering = audio.needsRecovery
        let enabled = !defaults.bool(forKey: "disabled")
        let mode = Mode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .pushToTalk
        machine = TalkMachine(mode: mode, enabled: enabled,
                              blocked: enabled && defaults.bool(forKey: "blocked"))
        if let data = defaults.data(forKey: "shortcut"),
           let stored = try? JSONDecoder().decode(Shortcut.self, from: data) {
            shortcut = stored
        }
        keys.shortcut = shortcut
        onlyWhenAlone = defaults.object(forKey: "onlyWhenAlone") as? Bool ?? true
        keys.onlyWhenAlone = onlyWhenAlone
        if defaults.object(forKey: "releaseDelay") != nil {
            delay = min(2, max(0, defaults.double(forKey: "releaseDelay")))
        }
        keys.send = { [weak self] event in self?.send(event) }
        self.watchdog.changed = { [weak self] session, status in
            self?.watchdogReport = (session, status)
            self?.refreshWatchdogStatus()
            self?.changed()
        }
        audio.start(target: machine.target, watchdog: self.watchdog) { [weak self] result in
            guard let self, !self.stopped else { return }
            // Superseded requests cannot confirm the new command. A verified
            // open still invalidates the previous mute, including per-mic rows.
            if result.requestID != self.requestID {
                if result.hasLiveInput {
                    self.snapshot = result
                    self.refreshPresentation()
                }
                return
            }
            self.snapshot = result
            if (self.machine.target == .live && result.target != .live) ||
                (self.machine.pressedAt != nil && !self.pressConnections.contains {
                    result.connections[$0.key] == $0.value
                }) {
                self.send(.interrupted)
            }
            self.refreshPresentation()
        }
        refreshKeys()
        guard automatic else { return }
        let timer = Timer(timeInterval: 0.015, target: TickTarget(self), selector: #selector(TickTarget.fire(_:)),
                          userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // A scheduled timer retains its target. Keep the session weak and handle
    // deadlines synchronously in the main run loop, including modal tracking.
    private final class TickTarget {
        weak var session: SessionCoordinator?

        init(_ session: SessionCoordinator) { self.session = session }

        @MainActor @objc func fire(_ timer: Timer) {
            guard let session else { timer.invalidate(); return }
            session.tick()
        }
    }

    // Either queue can report first. Publish only after both report the same session.
    private func refreshWatchdogStatus() {
        let current = enabled && privacyEnabled && snapshot.requestID >= protectionStart &&
            snapshot.watchdogSession != nil && snapshot.watchdogSession == watchdogReport.session
        let status = current ? watchdogReport.status : .off
        if watchdogStatus != status { watchdogStatus = status }
    }

    private func refreshPresentation() {
        refreshWatchdogStatus()
        presentation.update(machine: machine, snapshot: snapshot, now: now, current: snapshot.requestID == requestID)
        changed()
    }

    public func send(_ event: TalkMachine.Event) {
        guard !stopped else { return }
        switch event {
        case .disable: return // lifecycle command only
        case .interrupted: audio.interruptPendingOpens()
        case .mute: break
        case .timer where machine.deadline != nil: break // Release must expire even during a confirmation.
        default:
            guard !recovering, !confirming else { return }
        }
        switch event {
        case .open where needsMuteBeforeLive: return
        case .down, .soloDown, .open:
            guard !snapshot.connections.isEmpty else { return }
        default: break
        }
        var next = machine
        next.handle(event, now: now, delay: delay)
        if case .enable = event, defaults.bool(forKey: "blocked") { next.handle(.block, now: now) }
        let newPress = machine.pressedAt == nil && next.pressedAt != nil
        let explicitOpen: Bool
        if case .open = event {
            explicitOpen = next.target == .live
        } else {
            explicitOpen = newPress && next.target == .live && snapshot.mixedSummary != nil && !needsMuteBeforeLive
        }
        if newPress || explicitOpen || (next.target == .live && machine.target != .live) {
            if let issue = keys.sessionIssue {
                interrupt(issue)
                return
            }
            shortcutIssue = nil
        }
        guard next != machine || explicitOpen else { return }
        if newPress { pressConnections = snapshot.connections }
        let connections = explicitOpen ? snapshot.connections : pressConnections
        if next.pressedAt == nil { pressConnections = [:] }
        let old = machine
        machine = next
        keys.held = next.pressedAt != nil
        if old.target != next.target || explicitOpen {
            requestID &+= 1
            audio.set(next.target, connections: connections, requestID: requestID)
        }
        if (old.intent == .disabled) != (next.intent == .disabled) ||
           (old.intent == .blocked) != (next.intent == .blocked) {
            defaults.set(!enabled, forKey: "disabled")
            if next.intent == .blocked { defaults.set(true, forKey: "blocked") }
            if case .unblock = event { defaults.set(false, forKey: "blocked") }
            refreshKeys()
        }
        refreshPresentation()
    }

    private func interrupt(_ reason: String) {
        shortcutIssue = reason
        keys.resetHold()
        send(.interrupted)
        changed()
    }

    @MainActor private func tick() {
        if enabled && !recovering && !confirming && machine.intent != .blocked {
            keys.auditHeldKey()
        }
        if machine.pressedAt != nil || machine.deadline != nil { send(.timer) }
        if let deadline = presentation.deadline, now >= deadline { refreshPresentation() }
        if now >= nextSessionCheck && (machine.target == .live || machine.pressedAt != nil) {
            nextSessionCheck = now + 0.3
            if let issue = keys.sessionIssue { interrupt(issue) }
        }
        if enabled && now >= nextPermissionCheck {
            nextPermissionCheck = now + 2
            if listening && (!keys.listening || !CGPreflightListenEventAccess()) {
                send(.interrupted)
                keys.stop()
            }
            refreshKeys()
        }
    }

    public func refreshKeys(request: Bool = false) {
        if enabled && !recovering && !confirming && machine.intent != .blocked { keys.start(request: request) }
        else { keys.stop() }
        if listening != keys.listening || registered != keys.registered {
            listening = keys.listening
            registered = keys.registered
            changed()
        }
    }

    public func canToggle(selected: Bool, available: Bool) -> Bool {
        !privacyEnabled && !snapshot.controlAllInputs && !recovering && !confirming &&
            ProtectionPolicy.canToggle(selected: selected, available: available, intent: machine.intent)
    }

    public var canToggleAllInputs: Bool {
        !privacyEnabled && !recovering && !confirming && !stopped
    }

    public func setControlAllInputs(_ value: Bool, confirm: ([InputDevice]) -> Bool) {
        guard canToggleAllInputs, value != snapshot.controlAllInputs else { return }
        if value {
            if machine.target == .live || machine.pressedAt != nil { send(.configure(machine.mode)) }
            audio.controlAllInputs()
        } else {
            deselect(.automaticInputs, confirm: confirm)
        }
    }

    public func setControlled(_ uid: String, _ controlled: Bool, confirm: () -> Bool) {
        guard !privacyEnabled, !snapshot.controlAllInputs, !recovering, !confirming, !stopped else { return }
        if !controlled {
            deselect(.input(uid)) { _ in confirm() }
            return
        }
        // Adding a mic should never unmute it as a side effect of checking a box.
        if controlled && machine.target == .live { send(.configure(machine.mode)) }
        audio.setControlled(uid, controlled)
    }

    @discardableResult
    private func deselect(_ change: AudioSession.Deselection, confirm: ([InputDevice]) -> Bool) -> Bool {
        guard let devices = audio.prepareDeselect(change) else { return false }
        if devices.isEmpty || !enabled {
            audio.finishDeselect(change, confirmed: [])
            return true
        }
        confirming = true
        refreshKeys()
        defer {
            confirming = false
            refreshKeys()
        }
        if machine.pressedAt != nil { send(.interrupted) }
        let accepted = confirm(devices)
        audio.finishDeselect(change, confirmed: accepted ? devices : nil)
        return accepted
    }

    public func setGlobalDualMute(_ enabled: Bool) {
        guard !privacyEnabled else { return }
        audio.setGlobalDualMute(enabled)
    }

    public func setDualMute(_ uid: String, _ enabled: Bool) {
        audio.setDualMute(uid, enabled)
    }

    public func configure(_ mode: Mode) {
        keys.resetHold()
        shortcutIssue = nil
        defaults.set(mode.rawValue, forKey: "mode")
        send(.configure(mode))
    }

    public func setOnlyWhenAlone(_ enabled: Bool) {
        send(.configure(machine.mode))
        onlyWhenAlone = enabled
        keys.onlyWhenAlone = enabled
        defaults.set(enabled, forKey: "onlyWhenAlone")
    }

    public func setShortcut(_ value: Shortcut) {
        shortcutIssue = nil
        send(.configure(machine.mode))
        keys.shortcut = value
        shortcut = value
        registered = keys.registered
        defaults.set(try? JSONEncoder().encode(value), forKey: "shortcut")
        changed()
    }

    public func pauseShortcut(_ paused: Bool) {
        keys.paused = paused
        registered = keys.registered
        shortcutIssue = nil
        if paused { send(.interrupted) }
    }

    public var canRestore: Bool {
        !recovering && !confirming && machine.target != .blocked && (!enabled || (!privacyEnabled && !snapshot.controlAllInputs))
    }

    public func restoreWaiting(_ uid: String) {
        guard canRestore, snapshot.waiting.contains(uid),
              let device = snapshot.inventory.devices.first(where: { $0.uid == uid }) else { return }
        audio.restoreWaiting(device)
    }

    public var canTogglePrivacy: Bool {
        !recovering && !confirming && !stopped && !(privacyEnabled && machine.intent == .blocked)
    }

    public func setPrivacy(_ enabled: Bool, confirm: ([InputDevice]) -> Bool = { _ in false },
                           muteIfLive: @escaping ([InputDevice]) -> Bool = { _ in false }) {
        guard privacyEnabled != enabled, canTogglePrivacy else { return }
        if enabled {
            // An old snapshot and an old armed callback may both be queued on main.
            requestID &+= 1
            protectionStart = requestID
            audio.enablePrivacy(requestID: requestID) { [weak self, requestID] live in
                guard let self, !self.stopped, self.privacyEnabled, self.requestID == requestID else { return }
                if muteIfLive(live) { self.send(.mute) }
            }
        } else if !deselect(.leavePrivacy, confirm: confirm) {
            return
        }
        privacyEnabled = enabled
        refreshWatchdogStatus()
        defaults.set(enabled, forKey: "privacyEnabled")
        changed()
    }

    public func retryWatchdog() { watchdog.retry() }

    public func continueRecovery() {
        guard recovering else { return }
        recovering = false
        audio.continueRecovery()
        keys.resetHold()
        refreshKeys()
        refreshPresentation()
    }

    public func disableAndRestore() {
        guard enabled && !stopped else { return }
        recovering = false
        machine = TalkMachine(mode: machine.mode, enabled: false)
        keys.held = false
        pressConnections = [:]
        defaults.set(true, forKey: "disabled")
        requestID &+= 1
        protectionStart = requestID
        audio.disableAndRestore(requestID: requestID)
        refreshPresentation()
        refreshKeys()
    }

    public func stop(reason: TerminationReason) {
        stopped = true
        timer?.invalidate()
        keys.stop()
        audio.stop(reason: reason)
    }
}
