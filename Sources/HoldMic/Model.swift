import AppKit
import HoldMicCore
import HoldMicMac

// The status menu and Settings share the same rows, including unplugged mics.
struct MicrophoneRow: Identifiable {
    let id: String
    let name: String
    let selected: Bool
    let available: Bool
    let detail: String?
    let badges: [String]
}

extension Snapshot {
    var microphones: [MicrophoneRow] {
        var rows = inventory.devices.map { device in
            let detail: String?
            switch deviceStates[device.uid] {
            case .live: detail = "Live"
            case .muted: detail = dualMutedUIDs.contains(device.uid) ? "Dual muted" : "Muted"
            case .error: detail = "Unconfirmed"
            default: detail = device.supportsControl ? nil : "No mute or gain control"
            }
            var badges = [String]()
            if device.isDefault { badges.append("Default") }
            if device.isVirtual { badges.append("Virtual") }
            return MicrophoneRow(id: device.uid, name: device.name, selected: selection.names[device.uid] != nil,
                                 available: device.supportsControl, detail: detail, badges: badges)
        }
        for uid in selection.disconnected(in: inventory) {
            rows.append(MicrophoneRow(id: uid, name: selection.names[uid] ?? uid, selected: true,
                                      available: false, detail: "Disconnected", badges: []))
        }
        return rows
    }

    var controlledInputs: [InputDevice] {
        inventory.devices.filter { selection.names[$0.uid] != nil }
    }

    var selectionSummary: String {
        let total = selection.names.count
        let connected = controlledInputs
        if total == 0 { return "No microphones selected" }
        if connected.count < total { return "\(connected.count) of \(total) selected microphones connected" }
        if total == 1 { return connected[0].name }
        return "\(total) microphones selected"
    }
}

final class Model: ObservableObject {
    private let audio: AudioSession
    private let keys = GlobalKeys()
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var nextSessionCheck: TimeInterval = 0
    private var nextPermissionCheck: TimeInterval = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @Published private(set) var machine: TalkMachine
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var presentation = MicrophonePresentation()
    @Published private(set) var listening = false
    @Published private(set) var registered = false
    @Published private(set) var shortcutIssue: String?
    @Published private(set) var shortcut = Shortcut.rightOption
    @Published private(set) var onlyWhenAlone = true
    @Published var menuBarStyle = MenuBarStyle.defaultStyle {
        didSet {
            defaults.set(menuBarStyle.rawValue, forKey: "menuBarStyle")
            changed()
        }
    }
    @Published var hudStyle = HUDStyle.load(from: .standard) {
        didSet {
            hudStyle.save(to: defaults)
            changed()
        }
    }
    @Published var hudLayout = HUDLayout.load(from: .standard) {
        didSet {
            hudLayout.save(to: defaults)
            changed()
        }
    }
    @Published var showHUD = true {
        didSet {
            defaults.set(showHUD, forKey: "showHUD")
            changed()
        }
    }
    @Published var alwaysShowHUDWhileLive = false {
        didSet {
            defaults.set(alwaysShowHUDWhileLive, forKey: "alwaysShowHUDWhileLive")
            changed()
        }
    }
    @Published var playSounds = false {
        didSet {
            defaults.set(playSounds, forKey: "playSounds")
            changed()
        }
    }
    @Published var delay: TimeInterval = 0.15 {
        didSet { defaults.set(delay, forKey: "releaseDelay") }
    }
    var changed: () -> Void = {}
    let recovering: Bool

    var indicator: Indicator {
        if machine.intent == .standby && !listening && !registered && !shortcut.canPoll && snapshot.audio == .muted { return .error }
        return presentation.indicator
    }
    var enabled: Bool { machine.intent != .disabled }
    var shortcutStatus: String {
        if !enabled { return "Disabled" }
        if machine.intent == .blocked { return "Blocked · Unblock to use the shortcut" }
        if keys.paused { return "Recording a new shortcut" }
        if let shortcutIssue { return shortcutIssue }
        if machine.pressedAt != nil { return "\(shortcut.label) held" }
        if registered { return "\(shortcut.label) registered with macOS" }
        if !listening {
            return shortcut.canPoll ? "Checking \(shortcut.label) · Limited access" : "Shortcut unavailable"
        }
        return "Waiting for \(shortcut.label)"
    }

    init(folder: URL) throws {
        audio = try AudioSession(folder: folder)
        recovering = audio.needsRecovery
        let enabled = !recovering && !defaults.bool(forKey: "disabled")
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
        if let value = defaults.string(forKey: "menuBarStyle"), let style = MenuBarStyle(rawValue: value) {
            menuBarStyle = style
        }
        showHUD = defaults.object(forKey: "showHUD") as? Bool ?? true
        alwaysShowHUDWhileLive = defaults.bool(forKey: "alwaysShowHUDWhileLive")
        playSounds = defaults.bool(forKey: "playSounds")
        if defaults.object(forKey: "releaseDelay") != nil {
            delay = min(2, max(0, defaults.double(forKey: "releaseDelay")))
        }
        if recovering { defaults.set(true, forKey: "disabled") }
        keys.send = { [weak self] event in self?.send(event) }
        audio.start(target: machine.target) { [weak self] result in
            guard let self else { return }
            self.snapshot = result
            self.refreshPresentation()
        }
        refreshKeys()
        let timer = Timer(timeInterval: 0.015, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func refreshPresentation() {
        presentation.update(machine: machine, snapshot: snapshot, now: now)
        changed()
    }

    func send(_ event: TalkMachine.Event) {
        switch event {
        case .down, .soloDown, .open:
            guard !snapshot.controlledInputs.isEmpty else { return }
        default: break
        }
        var next = machine
        next.handle(event, now: now, delay: delay)
        if case .enable = event, defaults.bool(forKey: "blocked") { next.handle(.block, now: now) }
        let newPress = machine.pressedAt == nil && next.pressedAt != nil
        if newPress || (next.target == .live && machine.target != .live) {
            if let issue = keys.sessionIssue {
                interrupt(issue)
                return
            }
            shortcutIssue = nil
        }
        guard next != machine else { return }
        let old = machine
        machine = next
        keys.held = next.pressedAt != nil
        if old.target != next.target { audio.set(next.target) }
        if (old.intent == .disabled) != (next.intent == .disabled) ||
           (old.intent == .blocked) != (next.intent == .blocked) {
            defaults.set(!enabled, forKey: "disabled")
            defaults.set(next.intent == .blocked, forKey: "blocked")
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

    private func tick() {
        if enabled && machine.intent != .blocked {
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

    func refreshKeys(request: Bool = false) {
        if enabled && machine.intent != .blocked { keys.start(request: request) }
        else { keys.stop() }
        if listening != keys.listening || registered != keys.registered {
            listening = keys.listening
            registered = keys.registered
            changed()
        }
    }

    func canToggle(_ row: MicrophoneRow) -> Bool {
        row.selected ? machine.intent != .blocked : row.available
    }

    func setControlled(_ row: MicrophoneRow, _ controlled: Bool) {
        guard canToggle(row), row.selected != controlled else { return }
        // Adding a mic should never unmute it as a side effect of checking a box.
        if controlled && machine.target == .live { send(.configure(machine.mode)) }
        audio.setControlled(row.id, controlled)
    }

    func setDualMute(_ row: MicrophoneRow, _ enabled: Bool) {
        audio.setDualMute(row.id, enabled)
    }

    func configure(_ mode: Mode) {
        keys.resetHold()
        shortcutIssue = nil
        defaults.set(mode.rawValue, forKey: "mode")
        send(.configure(mode))
    }

    func setOnlyWhenAlone(_ enabled: Bool) {
        send(.configure(machine.mode))
        onlyWhenAlone = enabled
        keys.onlyWhenAlone = enabled
        defaults.set(enabled, forKey: "onlyWhenAlone")
    }

    func setShortcut(_ value: Shortcut) {
        shortcutIssue = nil
        send(.configure(machine.mode))
        keys.shortcut = value
        shortcut = value
        registered = keys.registered
        defaults.set(try? JSONEncoder().encode(value), forKey: "shortcut")
        changed()
    }

    func pauseShortcut(_ paused: Bool) {
        keys.paused = paused
        registered = keys.registered
        shortcutIssue = nil
        if paused { send(.interrupted) }
    }

    func stop() {
        timer?.invalidate()
        keys.stop()
        audio.stopAndRestore()
    }
}
