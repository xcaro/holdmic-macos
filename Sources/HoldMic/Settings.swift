import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

private enum SettingsTab: String, CaseIterable {
    case controls = "Controls"
    case microphones = "Microphones"
    case hud = "HUD & Sound"
    case general = "General"

    var symbol: String {
        switch self {
        case .controls: return "slider.horizontal.3"
        case .microphones: return "mic"
        case .hud: return "display"
        case .general: return "gearshape"
        }
    }
}

@Observable
private final class SettingsSelection {
    var tab: SettingsTab = .controls
}

@MainActor
final class SettingsWindow {
    private let selection = SettingsSelection()
    private let window: NSWindow

    init(model: Model) {
        if model.snapshot.selection.names.isEmpty { selection.tab = .microphones }
        let view = SettingsView(model: model, selection: selection)
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "HoldMic Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.center()
    }

    func show(forInputMonitoring: Bool = false) {
        if forInputMonitoring { selection.tab = .controls }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @ObservedObject var model: Model
    let selection: SettingsSelection
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    SettingsTabButton(tab: tab, selection: selection)
                }
            }
            .padding(.vertical, 9)

            Divider()
            status
            Divider()

            ScrollView {
                panel
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }
            .id(selection.tab)
            .background(Color.primary.opacity(0.036))
        }
        .frame(width: 524, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var panel: some View {
        switch selection.tab {
        case .controls: ControlsSettingsView(model: model)
        case .microphones: MicrophonesSettingsView(model: model)
        case .hud: HUDSettingsView(model: model)
        case .general: GeneralSettingsView(model: model)
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            Button {
                selection.tab = .microphones
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: model.indicator.statusImage(style: model.menuBarStyle, dark: scheme == .dark))
                        .accessibilityHidden(true)
                    Text(model.indicator.rawValue)
                        .fontWeight(.semibold)
                        .foregroundStyle(model.indicator == .error ? Color.orange : Color.primary)
                        .fixedSize()
                    Divider().frame(height: 14)
                    Text(model.snapshot.selectionSummary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if selection.tab != .microphones {
                        Image(systemName: "chevron.right")
                            .font(.caption.bold())
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show microphones")
            if !model.enabled {
                Button("Enable") { model.send(.enable) }
            }
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .frame(height: 40)
        .background(.background.opacity(0.45))
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selection: SettingsSelection
    @State private var hovering = false

    var body: some View {
        let selected = selection.tab == tab
        Button {
            selection.tab = tab
        } label: {
            VStack(spacing: 4) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(tab.rawValue)
                    .font(.callout.weight(selected ? .semibold : .medium))
            }
            .frame(width: 104, height: 54)
            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
            .background {
                RoundedRectangle(cornerRadius: 12)
                    .fill(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(hovering ? 0.06 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 2)
            content
        }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .background {
            RoundedRectangle(cornerRadius: 13)
                .fill(.background)
                .overlay {
                    if scheme == .dark {
                        RoundedRectangle(cornerRadius: 13).fill(.white.opacity(0.065))
                    }
                }
        }
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.quaternary).allowsHitTesting(false) }
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var isOn: Bool

    init(_ title: String, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        SettingsRow {
            Toggle(isOn: $isOn) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
        }
    }
}

struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) {
            content
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 41, alignment: .leading)
    }
}
