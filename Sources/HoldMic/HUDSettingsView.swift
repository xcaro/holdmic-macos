import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDSettingsView: View {
    @ObservedObject var model: Model
    @State private var sample: Indicator = .live
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var previewAlignment: Alignment {
        let horizontal: HorizontalAlignment
        switch model.hudLayout.horizontal {
        case .left: horizontal = .leading
        case .center: horizontal = .center
        case .right: horizontal = .trailing
        }
        return Alignment(horizontal: horizontal, vertical: model.hudLayout.vertical == .top ? .top : .bottom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.showHUD {
                SettingsPreview(sample: $sample) {
                    HUDLabel(state: sample, style: model.hudStyle, preview: true)
                        .padding(13)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: previewAlignment)
                        .environment(\.layoutDirection, .leftToRight)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: model.hudLayout)
                }
            }
            SettingsGroup {
                SettingsSwitch("Show on-screen status", isOn: $model.showHUD)
                if model.showHUD {
                    Divider()
                    SettingsSwitch("Always show while live", isOn: $model.alwaysShowHUDWhileLive)
                    Divider()
                    SettingsRow {
                        Text("Style")
                            .accessibilityHidden(true)
                        Spacer()
                        Picker("HUD style", selection: $model.hudStyle) {
                            ForEach(HUDStyle.allCases, id: \.self) { style in
                                Text(style.isAvailable ? style.title : "\(style.title) (macOS 26+)")
                                    .tag(style)
                                    .selectionDisabled(!style.isAvailable)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    Divider()
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Position")
                            Text(model.hudLayout.positionName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityHidden(true)
                        Spacer()
                        HUDPositionPicker(layout: $model.hudLayout)
                    }
                }
            }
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
}
