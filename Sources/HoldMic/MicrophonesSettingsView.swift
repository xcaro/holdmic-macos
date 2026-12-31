import SwiftUI
import HoldMicCore
import HoldMicMac

struct MicrophonesSettingsView: View {
    @ObservedObject var model: Model

    var body: some View {
        let rows = model.snapshot.microphones
        VStack(alignment: .leading, spacing: 18) {
            SettingsSection("Microphones to control") {
                SettingsGroup {
                    if rows.isEmpty {
                        SettingsRow {
                            Label("No microphones found", systemImage: "mic.slash")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(rows) { mic in
                        if mic.id != rows.first?.id { Divider() }
                        microphone(mic)
                    }
                }

                Text("One shortcut controls all selected mics. When HoldMic is enabled, selecting a mic mutes the group. Restoring can unmute a mic. Disconnected mics wait for you to choose Restore.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
            }

            if !model.snapshot.selection.names.isEmpty {
                SettingsSection("Dual mute") {
                    Text("HoldMic mutes the device and sets its gain to zero when supported. Block always requests both, even when this option is off.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 2)
                }
            }
        }
    }

    private func microphone(_ mic: MicrophoneRow) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(isOn: Binding(get: { mic.selected }, set: { model.setControlled(mic, $0) })) {
                HStack(spacing: 7) {
                    Text(mic.name)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(mic.name)
                    ForEach(mic.badges, id: \.self) { badge in
                        Text(badge)
                            .font(.caption.weight(.medium))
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
                    .help("Restore the original settings. This may unmute the microphone.")
            } else if mic.selected {
                Toggle("Use dual mute every time", isOn: Binding(
                    get: { model.snapshot.dualMuteUIDs.contains(mic.id) },
                    set: { model.setDualMute(mic, $0) }))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 21)
                    .accessibilityLabel("Use dual mute every time for " + mic.name)
            }
        }
        .padding(.vertical, 12)
    }
}
