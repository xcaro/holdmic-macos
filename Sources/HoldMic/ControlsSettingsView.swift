import AppKit
import Carbon.HIToolbox
import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
struct ControlsSettingsView: View {
    @ObservedObject var model: Model
    @State private var monitor: Any?
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection("Mode") {
                SettingsGroup {
                    Picker("Mode", selection: Binding(get: { model.machine.mode }, set: { model.configure($0) })) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    Text(explanation)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                        .padding(.bottom, 12)

                    if model.machine.mode.talksWhileHeld {
                        Divider()
                        SettingsRow {
                            Text("Release delay")
                            Slider(value: $model.delay, in: 0...2, step: 0.05)
                                .accessibilityLabel("Release delay")
                                .accessibilityValue(delayText)
                            Text(delayText)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .trailing)
                        }
                    }
                }
            }

            SettingsSection("Global shortcut") {
                SettingsGroup {
                    shortcutRow
                    if model.shortcut.canPoll {
                        Divider()
                        SettingsSwitch("Only when pressed alone", isOn: Binding(
                            get: { model.onlyWhenAlone }, set: { model.setOnlyWhenAlone($0) }))
                    }
                    Divider()
                    monitoringRow
                }

                if let hint = shortcutHint {
                    Text(hint)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                }
            }

            SettingsSection("Sounds") {
                SettingsGroup {
                    SettingsRow {
                        Toggle("Play sounds", isOn: $model.playSounds)
                            .toggleStyle(.switch)
                            .fixedSize()
                        Spacer()
                        soundPicker("Mute sound", selection: $model.muteSound)
                        Spacer()
                        soundPicker("Unmute sound", selection: $model.unmuteSound)
                    }
                }
            }
        }
        .onChange(of: activity) { _, state in if state == .inactive { finish() } }
        .onDisappear { finish() }
    }

    private var delayText: String { "\(Int((model.delay * 1000).rounded())) ms" }

    private var explanation: String {
        switch model.machine.mode {
        case .hybrid:
            return "Hold to talk. Release to mute after the delay. Tap to stay unmuted. Tap again to mute immediately."
        case .pushToTalk: return "Hold to speak. Release to mute after the delay."
        case .pushToMute: return "Starts muted. Press and release once to unmute, then hold to mute."
        case .toggle: return "Press once to unmute. Press again to mute."
        }
    }

    private var shortcutRow: some View {
        SettingsRow {
            Label("Shortcut", systemImage: "keyboard")
            Spacer()
            if monitor == nil {
                Menu(model.shortcut.label) {
                    Button(Shortcut.rightOption.label) { model.setShortcut(.rightOption) }
                    Button(Shortcut.function.label) { model.setShortcut(.function) }
                    Menu("F keys") {
                        ForEach(Shortcut.functionKeys, id: \.code) { key in
                            Button(key.label) { model.setShortcut(key) }
                        }
                    }
                }
                .fixedSize()
                .accessibilityLabel("Shortcut, \(model.shortcut.label)")
                Button("Record…") { record() }
            } else {
                Text("Press keys or Esc to cancel")
                    .foregroundStyle(.secondary)
                Button("Cancel") { finish() }
            }
        }
    }

    private var monitoringRow: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 3) {
                Text("Input Monitoring")
                Text(model.shortcutStatus)
                    .font(.callout)
                    .foregroundStyle(model.shortcutIssue == nil ? Color.secondary : .orange)
            }
            Spacer(minLength: 0)
            if model.listening {
                Label {
                    Text("Granted").foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
                .font(.callout)
            } else if model.enabled && model.machine.intent != .blocked {
                Button("Request Access") { model.refreshKeys(request: true) }
            }
        }
    }

    private var shortcutHint: String? {
        if model.registered {
            return "macOS may reserve this key for HoldMic. Enable Input Monitoring to let other apps receive it too."
        }
        if !model.listening && model.enabled && model.machine.intent != .blocked {
            return "Enable HoldMic in System Settings → Privacy & Security → Input Monitoring. After a rebuild, remove the old entry, add the new app and reopen it."
        }
        if model.shortcut.canPoll && model.onlyWhenAlone {
            let hint = "Other keys cancel the hold and mute immediately."
            let delay = Int(TalkMachine.soloPressDelay * 1000)
            switch model.machine.mode {
            case .hybrid: return "\(hint) The mic opens after \(delay) ms or on release for a shorter tap."
            case .pushToTalk: return "\(hint) Hold for \(delay) ms to unmute."
            case .pushToMute: return hint
            case .toggle: return "\(hint) Release Right Option to unmute."
            }
        }
        if model.shortcut == .function || Shortcut.functionKeys.contains(model.shortcut) {
            return "If a key controls a macOS feature, hold Fn to send the F key. Fn may also trigger the Globe key action."
        }
        return nil
    }

    private func soundPicker(_ title: String, selection: Binding<MicrophoneSound>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                Picker(title, selection: selection) {
                    ForEach(MicrophoneSound.allCases, id: \.self) { sound in
                        Text(sound.rawValue).tag(sound)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                Button("Preview \(title.lowercased())", systemImage: "play.fill") {
                    model.playSound(selection.wrappedValue.sound)
                }
                .labelStyle(.iconOnly)
                .disabled(selection.wrappedValue == .none)
                .help("Preview \(title.lowercased())")
            }
        }
        .disabled(!model.playSounds)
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
