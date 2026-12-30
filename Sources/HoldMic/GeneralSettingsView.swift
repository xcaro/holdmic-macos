import ServiceManagement
import SwiftUI
import HoldMicMac

struct GeneralSettingsView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection("Startup") {
                LoginItemSetting()
            }

            SettingsSection("Menu bar icon") {
                MenuBarStylePicker(selection: $model.menuBarStyle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LoginItemSetting: View {
    @State private var login = LoginItem()
    @Environment(\.controlActiveState) private var activity

    var body: some View {
        SettingsGroup {
            SettingsSwitch("Launch at Login", isOn: Binding(
                get: { login.registered },
                set: { login.setRegistered($0) }))
                .disabled(login.status == .notFound)

            if login.status == .requiresApproval {
                Divider()
                SettingsRow {
                    Text("Waiting for approval in System Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
            } else if login.status == .notFound {
                Divider()
                SettingsRow {
                    Text("Open the signed HoldMic.app bundle to configure login.")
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
