import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
func settingsWindow(model: Model) -> NSWindow {
    let view = SettingsView(model: model)
    let window = NSWindow(contentViewController: NSHostingController(rootView: view))
    window.title = "HoldMic Settings"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    window.center()
    return window
}

private struct SettingsView: View {
    @ObservedObject var model: Model
    @State private var monitor: Any?
    @Environment(\.controlActiveState) private var activity

    private var explanation: String {
        switch model.machine.mode {
        case .pushToTalk: return "Hold to speak. Release to mute after the delay."
        case .pushToMute: return "Starts muted. Press and release once to go live, then hold to mute."
        case .toggle: return "Press once to go live. Press again to mute."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Label {
                        Text(model.indicator.rawValue)
                    } icon: {
                        Image(nsImage: model.indicator.statusImage(style: model.menuBarStyle))
                    }
                    .font(.title3.bold())
                    .foregroundStyle(model.indicator == .error ? Color.orange : Color.primary)
                    Text(model.snapshot.selectionSummary)
                        .lineLimit(1).foregroundStyle(.secondary)
                }
                Spacer()
                if !model.enabled { Button("Enable") { model.send(.enable) } }
            }
            .padding(.horizontal, 22).padding(.top, 20)

            Form {
                Section("Microphones to control") {
                    let rows = model.snapshot.microphones
                    if rows.isEmpty { Text("No microphones found").foregroundStyle(.secondary) }
                    ForEach(rows) { mic in
                        Toggle(isOn: Binding(get: { mic.selected }, set: { model.setControlled(mic, $0) })) {
                            HStack(spacing: 6) {
                                Text(mic.name).lineLimit(2).truncationMode(.middle)
                                ForEach(mic.badges, id: \.self) { badge in
                                    Text(badge)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(.quaternary, in: Capsule())
                                        .fixedSize()
                                }
                                Spacer(minLength: 4)
                                if let detail = mic.detail {
                                    Text(detail).foregroundStyle(.secondary).font(.callout)
                                }
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!model.canToggle(mic))
                        if mic.selected {
                            Toggle("Use dual mute every time", isOn: Binding(
                                get: { model.snapshot.dualMuteUIDs.contains(mic.id) },
                                set: { model.setDualMute(mic, $0) }))
                                .toggleStyle(.checkbox).font(.callout).padding(.leading, 20)
                                .accessibilityLabel("Use dual mute every time for " + mic.name)
                        }
                    }
                    Text("One shortcut controls all checked mics. Unchecking restores mute and gain. Block always requests dual mute (mute and zero gain) when supported.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                Section("Microphone control") {
                    Picker("Mode", selection: Binding(get: { model.machine.mode }, set: model.configure)) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    Text(explanation).font(.callout).foregroundStyle(.secondary)
                    HStack {
                        Text("Release delay")
                        Slider(value: $model.delay, in: 0...2, step: 0.05)
                            .accessibilityLabel("Release delay")
                        Text("\(Int((model.delay * 1000).rounded())) ms")
                            .monospacedDigit().frame(width: 66, alignment: .trailing)
                    }
                    .disabled(model.machine.mode != .pushToTalk)
                }

                Section("Feedback") {
                    Toggle("Show microphone status on screen", isOn: $model.showHUD)
                    Toggle("Always show HUD while live", isOn: $model.alwaysShowHUDWhileLive)
                        .disabled(!model.showHUD)
                    Toggle("Play a sound when the mic opens or mutes", isOn: $model.playSounds)
                }

                Section("HUD style") {
                    HUDStylePicker(selection: $model.hudStyle)
                }

                Section("HUD position") {
                    HUDPositionPicker(layout: $model.hudLayout)
                }

                Section("Menu bar icon") {
                    MenuBarStylePicker(selection: $model.menuBarStyle)
                }

                Section("Startup") {
                    LoginItemSetting()
                }

                Section("Global shortcut") {
                    HStack {
                        Text(monitor == nil ? model.shortcut.label : "Press keys or Esc to cancel")
                            .fontWeight(.medium)
                        Spacer()
                        Button(monitor == nil ? "Record…" : "Cancel") {
                            if monitor == nil { record() } else { finish() }
                        }
                    }
                    HStack {
                        Text("Single key")
                        Spacer()
                        Button("Right Option ⌥") { finish(); model.setShortcut(.rightOption) }
                        Button("Fn / Globe") { finish(); model.setShortcut(.function) }
                        Menu("F keys") {
                            ForEach(Shortcut.functionKeys, id: \.code) { key in
                                Button(key.label) { finish(); model.setShortcut(key) }
                            }
                        }
                        .fixedSize()
                    }
                    if model.shortcut.canPoll {
                        Toggle("Only when pressed alone",
                               isOn: Binding(get: { model.onlyWhenAlone }, set: model.setOnlyWhenAlone))
                        if model.onlyWhenAlone {
                            Text("Other keys cancel the hold and mute immediately. Push to Talk waits 100 ms. Toggle opens on release.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    Text("If a key controls a macOS feature, hold Fn to send the F key. Fn may also trigger the Globe key action.")
                        .font(.callout).foregroundStyle(.secondary)
                }

                Section("Input Monitoring") {
                    HStack {
                        Label(model.shortcutStatus, systemImage: model.machine.pressedAt != nil ? "keyboard.fill" : "keyboard")
                        Spacer()
                        if !model.listening && model.enabled && model.machine.intent != .blocked {
                            Button("Request Access") { model.refreshKeys(request: true) }
                        }
                    }
                    Group {
                        if model.registered {
                            Text("macOS may reserve this shortcut for HoldMic. Enable Input Monitoring to let other apps receive it too.")
                        } else if model.listening {
                            Text("Keys still reach other apps. Press your shortcut to check that HoldMic detects it.")
                        } else if model.enabled && model.machine.intent != .blocked {
                            Text("Enable HoldMic in System Settings → Privacy & Security → Input Monitoring. After a rebuild, remove the old entry, add the new app and reopen it.")
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 504, height: 644)
        .onChange(of: activity) { _, state in if state == .inactive { finish() } }
        .onDisappear { finish() }
    }

    private func record() {
        model.pauseShortcut(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.isARepeat { return nil }
            if event.keyCode != kVK_Escape {
                let flags = event.cgEvent?.flags ?? []
                let prefix = [(CGEventFlags.maskControl, "⌃"), (.maskAlternate, "⌥"),
                              (.maskShift, "⇧"), (.maskCommand, "⌘")]
                    .compactMap { flags.contains($0.0) ? $0.1 : nil }.joined()
                model.setShortcut(Shortcut(code: event.keyCode, flags: flags, label: prefix + keyName(event)))
            }
            finish()
            return nil
        }
        if monitor == nil { model.pauseShortcut(false) }
    }

    private func finish() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            model.pauseShortcut(false)
        }
    }

    private func keyName(_ event: NSEvent) -> String {
        if let key = Shortcut.functionKeys.first(where: { $0.code == event.keyCode }) { return key.label }
        switch Int(event.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Tab: return "Tab"
        case kVK_Return: return "Return"
        case kVK_Delete: return "Delete"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        default:
            if let chars = event.charactersIgnoringModifiers, let first = chars.unicodeScalars.first {
                if (0xF704...0xF726).contains(first.value) { return "F\(first.value - 0xF704 + 1)" }
                if !CharacterSet.controlCharacters.contains(first) { return chars.uppercased() }
            }
            return "Key \(event.keyCode)"
        }
    }
}

private struct LoginItemSetting: View {
    @State private var login = LoginItem()
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        Toggle("Launch at Login", isOn: Binding(
            get: { login.registered },
            set: { login.setRegistered($0) }))
            .disabled(login.status == .notFound)
            .onAppear { login.refresh() }
            .onChange(of: activity) { _, value in
                if value != .inactive { login.refresh() }
            }
        if login.status == .requiresApproval {
            HStack {
                Text("Waiting for approval in System Settings.").foregroundStyle(.secondary)
                Spacer()
                Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
        } else if login.status == .notFound {
            Text("Open the signed HoldMic.app bundle to configure login.")
                .font(.callout).foregroundStyle(.secondary)
        }
        if let message = login.errorMessage {
            Text(message).font(.callout).foregroundStyle(.orange)
        }
    }
}
