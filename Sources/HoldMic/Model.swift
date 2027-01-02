import Combine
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
            case .live: detail = Indicator.live.rawValue
            case .muted: detail = dualMutedUIDs.contains(device.uid) ? "Dual muted" : Indicator.muted.rawValue
            case .error: detail = "Unconfirmed"
            default: detail = device.supportsControl ? nil : "No mute or gain control"
            }
            var badges = [String]()
            if waiting.contains(device.uid) { badges.append("Waiting for restore") }
            if device.isDefault { badges.append("Default") }
            if device.isVirtual { badges.append("Virtual") }
            return MicrophoneRow(id: device.uid, name: device.name, selected: selection.names[device.uid] != nil,
                                 available: device.supportsControl, detail: detail, badges: badges)
        }
        for uid in selection.disconnected(in: inventory) {
            rows.append(MicrophoneRow(id: uid, name: selection.names[uid] ?? uid, selected: true,
                                      available: false, detail: "Disconnected", badges: []))
        }
        for uid in waiting.subtracting(rows.map(\.id)).sorted() {
            rows.append(MicrophoneRow(id: uid, name: uid, selected: false, available: false,
                                      detail: "Disconnected", badges: ["Waiting for restore"]))
        }
        return rows
    }

    var selectionSummary: String {
        if let mixedSummary { return mixedSummary }
        let total = selection.names.count
        let connected = controlledInputs
        if total == 0 { return controlAllInputs ? "No controllable microphones connected" : "No microphones selected" }
        if connected.count < total { return "\(connected.count) of \(total) selected microphones connected" }
        if total == 1 { return connected[0].name }
        return "\(total) microphones selected"
    }
}

enum MenuPrivacyStatus: String {
    case on = "Privacy On"
    case protected = "Protected"
}

enum HUDVisibility: String, CaseIterable {
    case auto = "Auto"
    case whileLive = "While unmuted"
    case always = "Always"

    static func load(from defaults: UserDefaults) -> Self {
        if defaults.bool(forKey: "alwaysShowHUD") { return .always }
        return defaults.bool(forKey: "alwaysShowHUDWhileLive") ? .whileLive : .auto
    }

    func save(to defaults: UserDefaults) {
        // Older versions remember the previous visibility preference while Always is on.
        if self != .always {
            defaults.set(self == .whileLive, forKey: "alwaysShowHUDWhileLive")
        }
        defaults.set(self == .always, forKey: "alwaysShowHUD")
    }
}

/// SwiftUI adapter for the shared session and presentation preferences.
@MainActor
final class Model: ObservableObject {
    private let session: SessionCoordinator
    private let defaults: UserDefaults
    private var subscription: AnyCancellable?
    var changed: () -> Void {
        get { session.changed }
        set { session.changed = newValue }
    }
    var machine: TalkMachine { session.machine }
    var snapshot: Snapshot { session.snapshot }
    var presentation: MicrophonePresentation { session.presentation }
    var listening: Bool { session.listening }
    var registered: Bool { session.registered }
    var shortcutIssue: String? { session.shortcutIssue }
    var shortcut: Shortcut { session.shortcut }
    var onlyWhenAlone: Bool { session.onlyWhenAlone }
    var enabled: Bool { session.enabled }
    var recovering: Bool { session.recovering }
    var canToggleAllInputs: Bool { session.canToggleAllInputs }
    var controlAllInputs: Bool {
        get { privacyEnabled || snapshot.controlAllInputs }
        set { session.setControlAllInputs(newValue, confirm: confirmRestoreAutomaticInputs) }
    }
    var globalDualMute: Bool {
        get { privacyEnabled || snapshot.globalDualMute }
        set { session.setGlobalDualMute(newValue) }
    }
    var canTogglePrivacy: Bool { session.canTogglePrivacy }
    var privacyEnabled: Bool {
        get { session.privacyEnabled }
        set { session.setPrivacy(newValue, confirm: confirmRestoreAutomaticInputs, muteIfLive: warnLiveOnPrivacy) }
    }
    var needsMuteBeforeLive: Bool { session.needsMuteBeforeLive }
    var watchdogStatus: WatchdogStatus { session.watchdogStatus }
    var menuPrivacyStatus: MenuPrivacyStatus? {
        guard privacyEnabled else { return nil }
        // The icon can retain its previous state while a new request is pending.
        guard watchdogStatus == .armed, presentation.feedback != nil,
              [.muted, .standby, .blocked].contains(indicator),
              snapshot.allSelectedMicrophonesMuted, snapshot.waiting.isEmpty else { return .on }
        return .protected
    }
    func retryWatchdog() { session.retryWatchdog() }
    var recoveredPrivately: Bool { session.privacyRecovered }
    var indicator: Indicator { session.indicator }
    var shortcutStatus: String { session.shortcutStatus }
    var delay: TimeInterval {
        get { session.delay }
        set { session.delay = newValue }
    }

    @Published var menuBarStyle = MenuBarStyle.defaultStyle {
        didSet {
            defaults.set(menuBarStyle.rawValue, forKey: "menuBarStyle")
            changed()
        }
    }
    @Published var menuBarSymbol: MenuBarSymbol = .microphone {
        didSet {
            defaults.set(menuBarSymbol.rawValue, forKey: "menuBarSymbol")
            changed()
        }
    }
    @Published var menuBarMotion = MenuBarMotion.defaultMotion {
        didSet {
            defaults.set(menuBarMotion.rawValue, forKey: "menuBarMotion")
            changed()
        }
    }
    @Published var hudStyle: HUDStyle {
        didSet {
            hudStyle.save(to: defaults)
            changed()
        }
    }
    @Published var hudLayout: HUDLayout {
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
    @Published var hudVisibility: HUDVisibility {
        didSet {
            hudVisibility.save(to: defaults)
            changed()
        }
    }
    var hudFeedback: MicrophoneFeedback? {
        let whileLive = hudVisibility == .whileLive
        if showHUD && (hudVisibility == .always || (whileLive && snapshot.hasLiveInput)) {
            return MicrophoneFeedback(persistentHUD: presentation.hudFeedback?.state ?? indicator)
        }
        return presentation.hudFeedback?.forHUD(enabled: showHUD, alwaysShowWhileLive: whileLive)
    }
    @Published var playSounds = false {
        didSet {
            defaults.set(playSounds, forKey: "playSounds")
            changed()
        }
    }
    @Published var muteSound: MicrophoneSound {
        didSet {
            defaults.set(muteSound.rawValue, forKey: "muteSound")
            if playing?.name == oldValue.rawValue { playSound(nil) }
        }
    }
    @Published var unmuteSound: MicrophoneSound {
        didSet {
            defaults.set(unmuteSound.rawValue, forKey: "unmuteSound")
            if playing?.name == oldValue.rawValue { playSound(nil) }
        }
    }
    private var playing: NSSound?

    // Previews and confirmed transitions share one player and volume.
    func playSound(_ sound: NSSound?) {
        playing?.stop()
        playing = sound
        sound?.volume = 0.35
        sound?.play()
    }

    init(folder: URL, defaults: UserDefaults = .standard, session: AudioSession? = nil,
         keys: ShortcutSource = GlobalKeys(), clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         automatic: Bool = true, watchdog: WatchdogController? = nil) throws {
        self.defaults = defaults
        self.session = try SessionCoordinator(folder: folder, defaults: defaults, session: session,
                                              keys: keys, clock: clock, automatic: automatic, watchdog: watchdog)
        hudStyle = HUDStyle.load(from: defaults)
        hudLayout = HUDLayout.load(from: defaults)
        if let value = defaults.string(forKey: "menuBarStyle"), let style = MenuBarStyle(rawValue: value) {
            menuBarStyle = style
        }
        menuBarSymbol = defaults.string(forKey: "menuBarSymbol").flatMap(MenuBarSymbol.init(rawValue:)) ?? .microphone
        menuBarMotion = defaults.string(forKey: "menuBarMotion").flatMap(MenuBarMotion.init(rawValue:)) ?? .defaultMotion
        showHUD = defaults.object(forKey: "showHUD") as? Bool ?? true
        hudVisibility = HUDVisibility.load(from: defaults)
        playSounds = defaults.bool(forKey: "playSounds")
        muteSound = defaults.string(forKey: "muteSound").flatMap(MicrophoneSound.init(rawValue:)) ?? .defaultMute
        unmuteSound = defaults.string(forKey: "unmuteSound").flatMap(MicrophoneSound.init(rawValue:)) ?? .defaultUnmute
        subscription = self.session.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    func canToggle(_ row: MicrophoneRow) -> Bool {
        !snapshot.waiting.contains(row.id) && session.canToggle(selected: row.selected, available: row.available)
    }

    func setControlled(_ row: MicrophoneRow, _ controlled: Bool) {
        guard canToggle(row), row.selected != controlled else { return }
        session.setControlled(row.id, controlled, confirm: confirmDeselect)
    }

    func usesDualMute(_ row: MicrophoneRow) -> Bool {
        row.selected && (globalDualMute || snapshot.dualMuteUIDs.contains(row.id))
    }

    func setDualMute(_ row: MicrophoneRow, _ enabled: Bool) { session.setDualMute(row.id, enabled) }
    func send(_ event: TalkMachine.Event) { session.send(event) }
    func configure(_ mode: Mode) { session.configure(mode) }
    func refreshKeys(request: Bool = false) { session.refreshKeys(request: request) }
    func setOnlyWhenAlone(_ enabled: Bool) { session.setOnlyWhenAlone(enabled) }
    func setShortcut(_ value: Shortcut) { session.setShortcut(value) }
    func pauseShortcut(_ paused: Bool) { session.pauseShortcut(paused) }
    var confirmDeselect: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "Deselect and restore this microphone?"
        alert.informativeText = "Restoring its original settings may unmute this microphone."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Deselect and Restore")
        return alert.runModal() == .alertSecondButtonReturn
    }

    var warnLiveOnPrivacy: ([InputDevice]) -> Bool = { devices in
        Model.privacyLiveAlert(for: devices).runModal() == .alertSecondButtonReturn
    }

    static func privacyLiveAlert(for devices: [InputDevice]) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        let names = devices.map(\.name).joined(separator: ", ")
        alert.messageText = devices.count == 1 ? "A microphone is still unmuted" : "Microphones are still unmuted"
        alert.informativeText = "Privacy Mode is on. Choose OK to keep \(names) unmuted, or Mute All to mute every controlled microphone."
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Mute All")
        return alert
    }

    var confirmRestoreAutomaticInputs: ([InputDevice]) -> Bool = { devices in
        let alert = NSAlert()
        alert.messageText = "Return to your saved microphone selection?"
        let names = devices.map(\.name).joined(separator: ", ")
        alert.informativeText = "Restoring the original settings may unmute \(names)."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Turn Off and Restore")
        return alert.runModal() == .alertSecondButtonReturn
    }

    var canRestore: Bool { session.canRestore }
    func restoreWaiting(_ uid: String) { session.restoreWaiting(uid) }
    func disableAndRestore() { session.disableAndRestore() }
    func continueRecovery() { session.continueRecovery() }
    var terminationReason = TerminationReason.unexpected
    func stop() { session.stop(reason: terminationReason) }
}
