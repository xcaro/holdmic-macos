import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

enum SettingsTab: String, CaseIterable {
    case general = "General"
    case microphones = "Microphones"
    case controls = "Controls"
    case appearance = "Appearance"

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .microphones: return "mic"
        case .controls: return "slider.horizontal.3"
        case .appearance: return "paintpalette"
        }
    }

    func badge(for microphones: Selection) -> Int? {
        guard self == .microphones, !microphones.names.isEmpty else { return nil }
        return microphones.names.count
    }
}

@Observable
final class SettingsSelection {
    var tab: SettingsTab
    var maxContentHeight: CGFloat?

    init(microphones: Selection) {
        tab = microphones.names.isEmpty ? .microphones : .general
    }
}

@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let selection: SettingsSelection
    private let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: true)

    init(model: Model) {
        selection = SettingsSelection(microphones: model.snapshot.selection)
        super.init()
        window.title = "HoldMic Settings"
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(updateHeightLimit),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        updateHeightLimit()
        let content = SettingsView(model: model, selection: selection)
            .modifier(SettingsWindowSizing(window: window))
        let host = NSHostingController(rootView: content)
        window.contentViewController = host
        window.setContentSize(host.view.fittingSize)
        window.center()
    }

    func show(forInputMonitoring: Bool = false) {
        if forInputMonitoring { selection.tab = .controls }
        updateHeightLimit()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowDidChangeScreen(_ notification: Notification) {
        updateHeightLimit()
    }

    @objc private func updateHeightLimit() {
        guard let screen = window.screen ?? NSScreen.main else { return }
        selection.maxContentHeight = floor(window.contentRect(forFrameRect: screen.visibleFrame).height)
    }
}

struct SettingsWindowSizing: ViewModifier {
    weak var window: NSWindow?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resize(to: $0) }
            // Let AppKit animate through intermediate heights without moving the header.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
    }

    private func resize(to height: CGFloat) {
        guard let window else { return }
        var frame = window.frame
        let delta = height - window.contentRect(forFrameRect: frame).height
        frame.size.height += delta
        frame.origin.y -= delta
        if let visible = window.screen?.visibleFrame {
            frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        }
        guard window.isVisible, !reduceMotion else {
            window.setFrame(frame, display: true)
            return
        }
        // Even a return to the current height must cancel the previous animation.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(frame, display: true)
        }
    }
}

@MainActor
private struct SettingsView: View {
    @ObservedObject var model: Model
    let selection: SettingsSelection

    var body: some View {
        SettingsLayout(tab: selection.tab, maxHeight: selection.maxContentHeight) {
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases, id: \.self) { tab in
                    SettingsTabButton(tab: tab, selection: selection, badge: tab.badge(for: model.snapshot.selection))
                }
            }
            .padding(.vertical, 9)

            Divider()
            status
            Divider()
        } panel: {
            switch selection.tab {
            case .general: GeneralSettingsView(model: model)
            case .microphones: MicrophonesSettingsView(model: model) { selection.tab = .general }
            case .controls: ControlsSettingsView(model: model)
            case .appearance: AppearanceSettingsView(model: model)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 10) {
            Button {
                selection.tab = .microphones
            } label: {
                HStack(spacing: 8) {
                    MenuBarIconView(state: model.indicator,
                                    icon: MenuBarIcon(style: model.menuBarStyle, symbol: model.menuBarSymbol))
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

struct SettingsLayout<Header: View, Panel: View>: View {
    let tab: SettingsTab
    let maxHeight: CGFloat?
    @ViewBuilder let header: Header
    @ViewBuilder let panel: Panel

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                panel
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }
            .id(tab)
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.primary.opacity(0.036))
        }
        .frame(width: 524)
        // Ask for the full panel height, with scrolling only beyond the screen limit.
        .frame(maxHeight: maxHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct SettingsTabButton: View {
    let tab: SettingsTab
    let selection: SettingsSelection
    let badge: Int?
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
                    .overlay(alignment: .topTrailing) {
                        countBadge
                            .offset(y: -3)
                            .alignmentGuide(.trailing) { $0[.leading] }
                    }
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
        .accessibilityLabel(badge.map { "\(tab.rawValue), \($0) selected" } ?? tab.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var countBadge: some View {
        if let badge {
            Text(badge.formatted())
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(Color.accentColor, in: Capsule())
                .fixedSize()
        }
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
