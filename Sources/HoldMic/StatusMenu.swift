import AppKit
import HoldMicCore
import HoldMicMac

@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var iconStyle: MenuBarStyle?
    private var icons = [Indicator: NSImage]()
    private let menu = NSMenu()
    private let model: Model
    private let hud = MicrophoneHUD()
    private var sounds = MicrophoneSounds()
    private var playing: NSSound?
    private var tracking = false
    private var settings: NSWindow?

    init(model: Model) {
        self.model = model
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        item.button?.imagePosition = .imageOnly
        item.menu = menu
        model.changed = { [weak self] in self?.refresh() }
        refresh()
    }

    private func refresh() {
        let style = model.menuBarStyle
        if iconStyle != style {
            iconStyle = style
            item.length = max(NSStatusBar.system.thickness, style.size.width + 4)
            icons = Dictionary(uniqueKeysWithValues: Indicator.allCases.map { ($0, $0.statusImage(style: style)) })
        }
        let state = model.indicator
        let name = model.snapshot.selectionSummary
        let label = "\(name) · \(state.rawValue)"
        let image = icons[state == .standby ? .muted : state]
        if item.button?.image !== image { item.button?.image = image }
        item.button?.toolTip = label
        item.button?.setAccessibilityLabel(label)
        let feedback = model.presentation.feedback
        let hudFeedback = feedback?.forHUD(enabled: model.showHUD, alwaysShowWhileLive: model.alwaysShowHUDWhileLive)
        hud.update(hudFeedback, style: model.hudStyle, layout: model.hudLayout)
        if let sound = sounds.next(feedback, enabled: model.playSounds) {
            playing?.stop()
            playing = sound
            sound.volume = 0.35
            sound.play()
        } else if !model.playSounds || feedback == nil {
            playing?.stop()
            playing = nil
        }
        if tracking { rebuild() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }
    func menuWillOpen(_ menu: NSMenu) { tracking = true }
    func menuDidClose(_ menu: NSMenu) { tracking = false }

    @discardableResult
    private func add(_ title: String, _ action: Selector? = nil, symbol: String? = nil,
                     key: String = "") -> NSMenuItem {
        let row = NSMenuItem(title: title, action: action, keyEquivalent: key)
        row.target = self
        row.isEnabled = action != nil
        if let symbol { row.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(row)
        return row
    }

    private func rebuild() {
        menu.removeAllItems()
        let machine = model.machine
        let snapshot = model.snapshot
        let state = model.indicator
        add("HoldMic · \(state.rawValue)").image = icons[state]
        if case .error(let reasons) = snapshot.audio {
            for reason in reasons { add(reason) }
        }
        for issue in snapshot.restoreIssues { add("Restore pending · \(issue)") }
        if model.enabled {
            let shortcut = machine.pressedAt == nil ? model.shortcut.label : model.shortcutStatus
            add("\(machine.mode.rawValue)   ·   \(shortcut)")
            if let issue = model.shortcutIssue { add(issue, symbol: "exclamationmark.triangle") }
            if !model.listening && machine.intent != .blocked {
                add("Enable Input Monitoring…", #selector(permission), symbol: "keyboard")
            }
        }
        if snapshot.pendingRestores > 0 {
            add("Waiting to restore \(snapshot.pendingRestores) input(s)")
        } else if !model.enabled && model.recovering {
            add("Recovery finished · Enable to resume")
        }

        menu.addItem(.separator())
        if !model.enabled {
            add("Enable HoldMic", #selector(enable), symbol: "power")
        } else if machine.intent == .blocked {
            add("Unblock", #selector(unblock), symbol: "lock.open")
        } else {
            if !snapshot.selection.names.isEmpty {
                if machine.target == .live { add("Mute", #selector(mute), symbol: "mic.slash") }
                else if !snapshot.controlledInputs.isEmpty { add("Go Live", #selector(openMic), symbol: "mic") }
                add("Block Selected Mics", #selector(block), symbol: "lock")
            }
            add("Disable and Restore", #selector(disable), symbol: "power")
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Microphones to control"))
        let rows = snapshot.microphones
        if rows.isEmpty { add("No microphones found") }
        for mic in rows {
            let title = ([mic.name] + mic.badges + [mic.detail].compactMap { $0 }).joined(separator: "  ·  ")
            let row = add(title, #selector(toggleMicrophone(_:)))
            row.representedObject = mic.id
            row.isEnabled = model.canToggle(mic)
            row.state = mic.selected ? .on : .off
        }
        menu.addItem(.separator())
        add("Settings…", #selector(showSettings), symbol: "gearshape", key: ",")
        add("Quit and Restore", #selector(quit), key: "q")
    }

    @objc private func toggleMicrophone(_ row: NSMenuItem) {
        if let mic = model.snapshot.microphones.first(where: { $0.id == row.representedObject as? String }) {
            model.setControlled(mic, !mic.selected)
        }
    }

    @objc private func showSettings() {
        if settings == nil { settings = settingsWindow(model: model) }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    @objc private func permission() {
        showSettings()
        model.refreshKeys(request: true)
    }
    @objc private func enable() { model.send(.enable) }
    @objc private func disable() { model.send(.disable) }
    @objc private func mute() { model.send(.mute) }
    @objc private func openMic() { model.send(.open) }
    @objc private func block() { model.send(.block) }
    @objc private func unblock() { model.send(.unblock) }
    @objc private func quit() { NSApp.terminate(nil) }
}
