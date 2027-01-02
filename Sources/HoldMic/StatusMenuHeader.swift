import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
struct StatusMenuHeader: View {
    let indicator: Indicator
    let icon: MenuBarIcon
    let subtitle: String
    let shortcut: String?
    let privacyStatus: MenuPrivacyStatus?
    let messages: [String]

    init(model: Model) {
        let snapshot = model.snapshot
        indicator = model.indicator
        icon = MenuBarIcon(style: model.menuBarStyle, symbol: model.menuBarSymbol)
        subtitle = snapshot.mixedSummary ?? (model.enabled ? model.machine.mode.rawValue : snapshot.selectionSummary)
        let key = model.machine.pressedAt == nil ? model.shortcut.label : model.shortcutStatus
        shortcut = model.enabled ? key : nil
        privacyStatus = model.menuPrivacyStatus

        var notices = [String]()
        if privacyStatus != nil, let warning = model.watchdogStatus.warning { notices.append(warning) }
        if model.enabled, !snapshot.selection.disconnected(in: snapshot.inventory).isEmpty {
            notices.append("Microphone disconnected. HoldMic will retry when it reconnects.")
        }
        if model.recoveredPrivately && model.enabled && model.machine.target != .live {
            notices.append(snapshot.allSelectedMicrophonesMuted
                ? "Recovery complete. Selected microphones are muted."
                : "Couldn’t confirm that all selected microphones are muted.")
        }
        if case .error(let reasons) = snapshot.audio, reasons != snapshot.restoreIssues {
            notices.append(contentsOf: reasons)
        }
        notices += snapshot.recoveryWarnings
        notices += snapshot.restoreIssues.map { "Restore pending · \($0)" }
        if model.enabled, let issue = model.shortcutIssue { notices.append(issue) }
        if snapshot.pendingRestores > 0 {
            notices.append("Original settings saved. Restore when you’re ready.")
        }
        messages = notices
    }

    private var tint: Color {
        switch indicator {
        case .live: return .red
        case .blocked: return .yellow
        case .error: return .orange
        case .muted, .standby, .noDevice, .idle, .disabled: return .secondary
        }
    }

    private var modeAndShortcut: some View {
        HStack(spacing: 7) {
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.9)
                .truncationMode(.middle)
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .padding(.vertical, 2)
                    .padding(.horizontal, 6)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
                    .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary) }
            }
        }
    }

    private func privacyLabel(_ status: MenuPrivacyStatus) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.shield.fill")
                .imageScale(.large)
                .foregroundStyle(.blue)
                .accessibilityHidden(true)
            Text(status.rawValue)
                .accessibilityLabel(status == .protected
                    ? "Privacy Mode on, selected microphones protected" : "Privacy Mode on")
        }
        .font(.system(size: 11, weight: .medium))
        .fixedSize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text("HoldMic")
                            .font(.system(size: 15, weight: .semibold))
                            .fixedSize()
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            MenuBarIconView(state: indicator, icon: icon, scale: 0.75)
                                .accessibilityHidden(true)
                            Text(indicator.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.9)
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(tint.opacity(0.13), in: Capsule())
                    }
                    if let privacyStatus {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 0) {
                                modeAndShortcut
                                Spacer(minLength: 8)
                                privacyLabel(privacyStatus)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                modeAndShortcut
                                privacyLabel(privacyStatus)
                            }
                        }
                    } else {
                        modeAndShortcut
                    }
                }
            }
            .accessibilityElement(children: .combine)

            if !messages.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(messages.indices, id: \.self) { index in
                        Text(messages[index])
                    }
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(width: 310)
    }
}
