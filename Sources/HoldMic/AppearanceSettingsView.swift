import SwiftUI
import HoldMicMac

@MainActor
struct AppearanceSettingsView: View {
    @ObservedObject var model: Model

    var body: some View {
        let icon = MenuBarIcon(style: model.menuBarStyle, symbol: model.menuBarSymbol, motion: model.menuBarMotion)
        VStack(alignment: .leading, spacing: 18) {
            SettingsPreview(icon: icon, hudStyle: model.showHUD ? model.hudStyle : nil, layout: model.hudLayout)

            SettingsSection("Menu Bar Icon") {
                MenuBarStylePicker(selection: $model.menuBarStyle,
                                   symbol: $model.menuBarSymbol,
                                   motion: $model.menuBarMotion)
            }

            hud
        }
    }

    private var hud: some View {
        SettingsSection("On-Screen Status (HUD)") {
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
        }
    }

    private var visibilityExplanation: String {
        switch model.hudVisibility {
        case .auto: return "Shows changes briefly. Stays on while you hold to talk or mute."
        case .whileLive: return "Stays visible while a mic is unmuted. Other changes appear briefly."
        case .always: return "Stays visible even when HoldMic is idle or disabled."
        }
    }
}
