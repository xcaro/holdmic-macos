import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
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
        let icon = MenuBarIcon(style: model.menuBarStyle, symbol: model.menuBarSymbol, motion: model.menuBarMotion)
        let menuBar = model.hudLayout.followsMenuBarIcon
        VStack(alignment: .leading, spacing: 10) {
            if model.showHUD {
                SettingsPreview(sample: $sample, height: menuBar ? MenuBarPreview.hudPreviewHeight : 119) {
                    if menuBar {
                        MenuBarPreview(state: sample, icon: icon, hudStyle: model.hudStyle,
                                       hudScale: model.hudLayout.scale)
                    } else {
                        HUDLabel(state: sample, style: model.hudStyle, icon: icon, preview: true,
                                 scale: model.hudLayout.scale)
                            .padding(HUDLabel.shadowInsets)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: previewAlignment)
                            .environment(\.layoutDirection, .leftToRight)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: previewAlignment)
                    }
                }
            }
            SettingsGroup {
                SettingsSwitch("Show on-screen status", isOn: $model.showHUD)
                if model.showHUD {
                    Divider()
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Visibility")
                            Text(visibilityExplanation)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityHidden(true)
                        Spacer(minLength: 0)
                        Picker("HUD visibility", selection: $model.hudVisibility) {
                            ForEach(HUDVisibility.allCases, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                        .accessibilityHint(visibilityExplanation)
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
                        let value = Double(model.hudLayout.scale).formatted(.percent.precision(.fractionLength(0)))
                        Text("Size")
                            .accessibilityHidden(true)
                        Slider(value: $model.hudLayout.scale, in: HUDLayout.scaleRange, step: 0.05)
                            .accessibilityLabel("HUD size")
                            .accessibilityValue(value)
                        Text(value)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                            .accessibilityHidden(true)
                        Button("Reset HUD size", systemImage: "arrow.counterclockwise") {
                            model.hudLayout.scale = 1
                        }
                        .labelStyle(.iconOnly)
                        .disabled(model.hudLayout.scale == 1)
                        .help("Reset HUD size to 100%")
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

    private var visibilityExplanation: String {
        switch model.hudVisibility {
        case .auto: return "Shows changes briefly. Stays on while you hold to talk or mute."
        case .whileLive: return "Stays visible while a mic is unmuted. Other changes appear briefly."
        case .always: return "Stays visible even when HoldMic is idle or disabled."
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
