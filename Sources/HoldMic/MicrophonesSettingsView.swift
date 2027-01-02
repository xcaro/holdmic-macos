import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
struct MicrophonesSettingsView: View {
    @ObservedObject var model: Model
    let showGeneral: () -> Void

    var body: some View {
        let rows = model.snapshot.microphones
        VStack(alignment: .leading, spacing: 18) {
            if model.privacyEnabled {
                privacyBanner
            }

            SettingsSection("Microphones to control") {
                SettingsGroup {
                    SettingsSwitch("Control all microphones", isOn: $model.controlAllInputs)
                        .disabled(!model.canToggleAllInputs)
                    if rows.isEmpty {
                        Divider()
                        SettingsRow {
                            Label("No microphones found", systemImage: "mic.slash")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(rows) { mic in
                        Divider()
                        microphone(mic)
                    }
                }

                Text(model.needsMuteBeforeLive
                     ? "New mics stay muted. To include them, mute the group, then unmute it."
                     : "When enabled, new mics follow the group. If the group is unmuted, HoldMic confirms each new mic is muted before unmuting it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
            }

            SettingsSection("Dual mute") {
                SettingsGroup {
                    SettingsSwitch("Use dual mute for all selected microphones", isOn: $model.globalDualMute)
                        .disabled(model.privacyEnabled)
                }
                Text(model.privacyEnabled
                     ? "HoldMic mutes the mic and sets gain to zero when supported."
                     : "HoldMic mutes the mic and sets gain to zero when supported. Block always tries both. Turn this off to use each mic’s saved setting.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }
        }
    }

    private var privacyBanner: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .font(.title2)
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Managed by Privacy Mode")
                    .font(.headline)
                Text("Microphone selection and Dual mute are locked.")
                    .foregroundStyle(.secondary)
                Button("Manage in General →", action: showGeneral)
                    .buttonStyle(.link)
                    .accessibilityLabel("Manage in General")
            }
            .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
    }

    private func microphone(_ mic: MicrophoneRow) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: Binding(get: { mic.selected }, set: { model.setControlled(mic, $0) })) {
                HStack(spacing: 7) {
                    Text(mic.name)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(mic.name)
                    ForEach(mic.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                    if let detail = mic.detail {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!model.canToggle(mic))

            if !mic.available && model.snapshot.inventory.devices.contains(where: { $0.uid == mic.id }) {
                Text("This microphone has no writable mute or gain control.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if model.snapshot.waiting.contains(mic.id) {
                Button("Restore") { model.restoreWaiting(mic.id) }
                    .disabled(!model.canRestore || !mic.available)
                    .help(model.enabled && model.controlAllInputs
                          ? "Turn off Control all microphones before restoring this mic."
                          : "Restore the original settings. This may unmute the microphone.")
            } else if mic.selected {
                Toggle("Use dual mute every time", isOn: Binding(
                    get: { model.usesDualMute(mic) },
                    set: { model.setDualMute(mic, $0) }))
                    .toggleStyle(.checkbox)
                    .disabled(model.globalDualMute || model.controlAllInputs)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 21)
                    .accessibilityLabel("Use dual mute every time for " + mic.name)
            }
        }
        .padding(.vertical, 12)
    }
}
