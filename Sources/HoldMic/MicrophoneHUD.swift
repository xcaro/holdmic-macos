import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

private struct HUDLabel: View {
    let state: Indicator

    private var tint: Color {
        switch state {
        case .live: return .mint
        case .blocked: return .yellow
        case .muted: return .red
        default: return .orange
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: state.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.16), in: Circle())
            Text(state == .noDevice ? "NO MIC" : state.rawValue.uppercased())
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .tracking(1.1)
                .foregroundStyle(.white)
                .frame(width: 78)
                .padding(.trailing, 10)
        }
        .padding(7)
        .background(Color(white: 0.09).opacity(0.96), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
        .frame(width: 154, height: 48)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + state.rawValue)
    }
}

@MainActor
final class MicrophoneHUD: NSObject {
    private var panels: [NSPanel] = []
    private var last: MicrophoneFeedback?
    private var dismiss: Task<Void, Never>?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func update(_ feedback: MicrophoneFeedback?) {
        guard feedback != last else { return }
        last = feedback
        dismiss?.cancel()
        guard let feedback else { hide(); return }
        present(feedback.state)
        guard !feedback.persistent else { return }
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(feedback.state == .error ? 2200 : 1000)) }
            catch { return }
            self?.hide()
        }
    }

    @objc private func screensChanged() {
        guard let last, last.persistent || panels.contains(where: { $0.isVisible }) else { return }
        present(last.state)
    }

    private func hide() {
        for panel in panels { panel.orderOut(nil) }
    }

    private func present(_ state: Indicator) {
        let screens = NSScreen.screens
        if panels.count != screens.count {
            hide()
            panels = screens.map { _ in
                let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 154, height: 48),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                panel.level = .statusBar
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.animationBehavior = .none
                panel.contentView = NSHostingView(rootView: HUDLabel(state: state))
                return panel
            }
        }
        for (panel, screen) in zip(panels, screens) {
            if let view = panel.contentView as? NSHostingView<HUDLabel>, view.rootView.state != state {
                view.rootView = HUDLabel(state: state)
            }
            let origin = HUDLayout.origin(for: panel.frame.size, screen: screen.frame,
                                          visible: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
            if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            if !panel.isVisible { panel.orderFrontRegardless() }
        }
    }
}
