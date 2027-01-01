import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var icon = MenuBarIcon()
    private var icons = [Indicator: NSImage]()
    private var liveFrames = [Int: NSImage]()
    private var motionStartedAt: TimeInterval = 0
    private var motionTimer: Timer?
    private let menu = NSMenu()
    private let model: Model
    private lazy var hud = MicrophoneHUD(statusItem: item)
    private var sounds = MicrophoneSounds()
    private var tracking = false
    private var presentedRecovery = false
    private lazy var settings = SettingsWindow(model: model)

    private lazy var header = NSHostingView(rootView: StatusMenuHeader(model: model))
    private lazy var retryItem = command("Retry Crash Protection", #selector(retry), "arrow.clockwise")
    private lazy var permissionItem = command("Enable Input Monitoring…", #selector(permission), "keyboard")
    private lazy var enableItem = command("Enable HoldMic", #selector(enable), "play.circle")
    private lazy var unblockItem = command("Unblock", #selector(unblock), "lock.open")
    private lazy var muteItem = command("Mute", #selector(mute), "mic.slash")
    private lazy var liveItem = command("Go Live", #selector(openMic), "mic")
    private lazy var blockItem = command("Block Selected Mics", #selector(block), "lock")
    private lazy var disableItem = command("Disable and Restore", #selector(disable), "pause.circle")
    private let actionSeparator = NSMenuItem.separator()
    private let microphoneSection = NSMenuItem.sectionHeader(title: "Microphones")
    private let emptyItem = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
    private var deviceItems = [NSMenuItem]()

    init(model: Model) {
        self.model = model
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        item.button?.imagePosition = .imageOnly
        item.menu = menu
        model.changed = { [weak self] in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
    }

    deinit {
        motionTimer?.invalidate()
    }

    @objc nonisolated private func accessibilityOptionsChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.updateMenuBarIcon()
            self?.updateHUD()
        }
    }

    private func updateMenuBarIcon() {
        let style = model.menuBarStyle
        let symbol = model.menuBarSymbol
        if icons.isEmpty || icon.style != style || icon.symbol != symbol {
            icon.style = style
            icon.symbol = symbol
            item.length = max(NSStatusBar.system.thickness, style.size.width + 4)
            icons = Dictionary(uniqueKeysWithValues: Indicator.allCases.map {
                ($0, $0.statusImage(style: style, symbol: symbol))
            })
            liveFrames.removeAll()
        }

        let state = model.indicator
        let motion = model.menuBarMotion.effective(for: state, machine: model.machine,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if icon.motion != motion {
            motionTimer?.invalidate()
            motionTimer = nil
            icon.motion = motion
            icon.frame = motion == .steady ? nil : MenuBarFrame()
            liveFrames.removeAll()
            motionStartedAt = ProcessInfo.processInfo.systemUptime
        }
        if motion == .steady {
            setIcon(icons[state == .standby ? .muted : state])
        } else {
            updateLiveFrame()
        }
    }

    private func updateLiveFrame() {
        guard let sharedFrame = icon.frame else { return }
        let blinkOn = MenuBarMotion.blinkOnFraction
        let period = MenuBarMotion.blinkPeriod
        let progress = ((ProcessInfo.processInfo.systemUptime - motionStartedAt) / period)
            .truncatingRemainder(dividingBy: 1)
        let frame = progress < blinkOn ? 0 : 1
        let phase = frame == 0 ? 0 : blinkOn
        if sharedFrame.phase != phase { sharedFrame.phase = phase }
        if liveFrames[frame] == nil {
            liveFrames[frame] = Indicator.live.statusImage(style: icon.style, symbol: icon.symbol,
                                                         motion: .blink, phase: phase)
        }
        setIcon(liveFrames[frame])
        guard motionTimer == nil else { return }
        let nextPhase = frame == 0 ? blinkOn : 1
        let interval = max(0.001, (nextPhase - progress) * period)
        let timer = Timer(fire: Date(timeIntervalSinceNow: interval), interval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.motionTimer = nil
                self.updateLiveFrame()
            }
        }
        motionTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func setIcon(_ image: NSImage?) {
        if item.button?.image !== image { item.button?.image = image }
    }

    private func updateHUD() {
        let hudFeedback = model.presentation.hudFeedback?.forHUD(
            enabled: model.showHUD, alwaysShowWhileLive: model.alwaysShowHUDWhileLive)
        hud.update(hudFeedback, indicator: model.indicator, style: model.hudStyle,
                   layout: model.hudLayout, icon: icon)
    }

    private func refresh() {
        updateMenuBarIcon()
        let label = "\(model.snapshot.selectionSummary) · \(model.indicator.rawValue)"
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel(label)
        updateHUD()
        let feedback = model.presentation.feedback
        if let sound = sounds.next(feedback, enabled: model.playSounds,
                                   muteSound: model.muteSound, unmuteSound: model.unmuteSound) {
            model.playSound(sound)
        } else if !model.playSounds || feedback == nil {
            model.playSound(nil)
        }
        if tracking { updateMenu() }
        if model.recovering, model.snapshot.target != .restore, !presentedRecovery {
            presentedRecovery = true
            DispatchQueue.main.async { [weak self] in self?.showRecovery() }
        }
    }

    private func showRecovery() {
        guard model.recovering else { return }
        let snapshot = model.snapshot
        let confirmed = !snapshot.selection.uids.isEmpty && snapshot.audio == .muted &&
            snapshot.selection.uids.allSatisfy { snapshot.deviceStates[$0] == .muted }
        let alert = NSAlert()
        alert.messageText = "HoldMic quit unexpectedly."
        alert.informativeText = confirmed
            ? "Your selected microphones have been muted for your privacy."
            : "Couldn’t confirm that all selected microphones are muted. Check each microphone in the menu."
        alert.addButton(withTitle: "Continue Using HoldMic")
        alert.addButton(withTitle: "Restore and Disable")
        if alert.runModal() == .alertSecondButtonReturn { model.disableAndRestore() }
        else { model.continueRecovery() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu.items.isEmpty {
            let status = NSMenuItem(title: "HoldMic", action: nil, keyEquivalent: "")
            status.isEnabled = false
            status.view = header
            emptyItem.isEnabled = false
            menu.items = [
                status, .separator(),
                enableItem, unblockItem, muteItem, liveItem, blockItem, permissionItem, retryItem, actionSeparator,
                microphoneSection, emptyItem, .separator(),
                command("Settings…", #selector(showSettings), "gearshape", key: ","),
                disableItem,
                command("Quit and Restore", #selector(quit), "rectangle.portrait.and.arrow.right", key: "q")
            ]
        }
        updateMenu()
    }

    func menuWillOpen(_ menu: NSMenu) { tracking = true }
    func menuDidClose(_ menu: NSMenu) { tracking = false }

    private func command(_ title: String, _ action: Selector, _ symbol: String? = nil, key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        if let symbol { row.image = menuIcon(symbol) }
        #if compiler(>=6.4)
        if #available(macOS 27, *) { row.preferredImageVisibility = .visible }
        #endif
        return row
    }

    private func menuIcon(_ symbol: String) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
    }

    private func updateMenu() {
        header.rootView = StatusMenuHeader(model: model)
        header.setFrameSize(header.fittingSize)

        let machine = model.machine
        let snapshot = model.snapshot
        let blocked = machine.intent == .blocked
        let active = model.enabled && !blocked && !model.recovering
        let hasSelection = !snapshot.selection.names.isEmpty
        retryItem.isHidden = !model.privacyEnabled || model.watchdogStatus != .unavailable
        permissionItem.isHidden = !active || model.listening
        enableItem.isHidden = model.enabled
        unblockItem.isHidden = !blocked
        muteItem.isHidden = !active || !hasSelection || machine.target != .live
        liveItem.isHidden = !active || model.needsMuteBeforeLive || snapshot.connections.isEmpty ||
            (machine.target == .live && snapshot.mixedSummary == nil)
        blockItem.isHidden = !active || !hasSelection
        disableItem.isHidden = !model.enabled
        actionSeparator.isHidden = [retryItem, permissionItem, enableItem, unblockItem, liveItem, muteItem, blockItem]
            .allSatisfy(\.isHidden)

        updateMicrophones(snapshot)
    }

    private func updateMicrophones(_ snapshot: Snapshot) {
        let rows = snapshot.microphones
        // Keep native menu items in place while a key is held or a device changes state.
        if !deviceItems.elementsEqual(rows, by: { $0.representedObject as? String == $1.id }) {
            for item in deviceItems { menu.removeItem(item) }
            let first = menu.index(of: microphoneSection) + 1
            deviceItems = rows.enumerated().map { index, mic in
                let item = command("", #selector(toggleMicrophone(_:)))
                item.representedObject = mic.id
                menu.insertItem(item, at: first + index)
                return item
            }
        }
        emptyItem.isHidden = !rows.isEmpty
        for (item, mic) in zip(deviceItems, rows) {
            let details = mic.badges + [mic.detail].compactMap { $0 }
            let description = ([mic.name] + details).joined(separator: " · ")
            let waiting = snapshot.waiting.contains(mic.id)
            item.isEnabled = waiting ? model.canRestore && mic.available : model.canToggle(mic)
            item.state = mic.selected ? .on : .off
            guard item.toolTip != description else { continue }
            item.toolTip = description
            item.setAccessibilityLabel(description)
            switch snapshot.deviceStates[mic.id] {
            case .live: item.image = menuIcon("mic.fill")
            case .muted: item.image = menuIcon("mic.slash")
            case .error: item.image = menuIcon("exclamationmark.triangle")
            default:
                let isVirtual = snapshot.inventory.devices.contains { $0.uid == mic.id && $0.isVirtual }
                item.image = menuIcon(mic.available ? (isVirtual ? "waveform" : "mic") : "exclamationmark.circle")
            }
            let name = (waiting ? "Restore " : "") + compactName(mic.name)
            #if compiler(>=5.10)
            if #available(macOS 14.4, *) {
                item.title = name
                item.subtitle = details.isEmpty ? nil : details.joined(separator: " · ")
                continue
            }
            #endif
            item.title = ([name] + details).joined(separator: " · ")
        }
    }

    // Keep distinguishing suffixes like device numbers, and expose the full name in the tooltip.
    private func compactName(_ name: String) -> String {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.menuFont(ofSize: 0)]
        let width: CGFloat = 210
        guard (name as NSString).size(withAttributes: attributes).width > width else { return name }
        var count = min(36, name.count - 1)
        while count > 2 {
            let suffix = count / 3
            let candidate = "\(name.prefix(count - suffix))…\(name.suffix(suffix))"
            if (candidate as NSString).size(withAttributes: attributes).width <= width { return candidate }
            count -= 1
        }
        return name
    }

    @objc private func toggleMicrophone(_ row: NSMenuItem) {
        if let mic = model.snapshot.microphones.first(where: { $0.id == row.representedObject as? String }) {
            if model.snapshot.waiting.contains(mic.id) { model.restoreWaiting(mic.id) }
            else { model.setControlled(mic, !mic.selected) }
        }
    }

    @objc private func showSettings() {
        settings.show()
    }

    @objc private func permission() {
        settings.show(forInputMonitoring: true)
        model.refreshKeys(request: true)
    }
    @objc private func retry() { model.retryWatchdog() }
    @objc private func enable() { model.send(.enable) }
    @objc private func disable() { model.disableAndRestore() }
    @objc private func mute() { model.send(.mute) }
    @objc private func openMic() { model.send(.open) }
    @objc private func block() { model.send(.block) }
    @objc private func unblock() { model.send(.unblock) }
    @objc private func quit() {
        model.terminationReason = .userQuit
        NSApp.terminate(nil)
    }
}
