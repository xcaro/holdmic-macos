import ServiceManagement
import SwiftUI
import HoldMicMac

struct GeneralSettingsView: View {
    @ObservedObject var model: Model
    @State private var login = LoginItem()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection("Startup") {
                LoginItemSetting(login: $login)
            }

            SettingsSection("Privacy & Safety") {
                SettingsGroup {
                    SettingsSwitch("Keep microphones muted after interruptions", isOn: $model.privacyEnabled)
                        .disabled(model.recovering)
                    Divider()
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Attempt to keep selected microphones muted after a crash, logout, shutdown, or restart. Quit and Restore and Disable and Restore will still restore your original settings.")
                            if model.privacyEnabled {
                                Text("Protection is best-effort. Devices may reset before HoldMic starts.")
                                if login.status != .enabled {
                                    Text("HoldMic can reapply mute after you open the app.")
                                }
                                if model.watchdogStatus == .armed {
                                    Label("Crash protection is active", systemImage: "checkmark.shield")
                                }
                                if let warning = model.watchdogStatus.warning {
                                    Text(warning).foregroundStyle(.orange)
                                    if model.watchdogStatus == .unavailable {
                                        Button("Retry", action: model.retryWatchdog)
                                    }
                                }
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            SettingsSection("Menu bar icon") {
                MenuBarStylePicker(selection: $model.menuBarStyle,
                                   symbol: $model.menuBarSymbol,
                                   motion: $model.menuBarMotion)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LoginItemSetting: View {
    @Binding var login: LoginItem
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        SettingsGroup {
            SettingsSwitch("Launch at Login", isOn: Binding(
                get: { login.registered },
                set: { login.setRegistered($0) }))
                .disabled(!login.canConfigure)

            if login.status == .requiresApproval {
                Divider()
                SettingsRow {
                    Text("Waiting for approval in System Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
            } else if !login.canConfigure {
                Divider()
                SettingsRow {
                    Text("Open HoldMic.app to configure Launch at Login.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = login.errorMessage {
                Divider()
                SettingsRow {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .onAppear { login.refresh() }
        .onChange(of: activity) { _, value in
            if value != .inactive { login.refresh() }
        }
    }
}
