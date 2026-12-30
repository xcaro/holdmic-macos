import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
final class MicrophoneHUD: NSObject {
    private var panels: [NSPanel] = []
    private var last: MicrophoneFeedback?
    private var style = HUDStyle.defaultStyle
    private var layout = HUDLayout()
    private var dismiss: Task<Void, Never>?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    func update(_ feedback: MicrophoneFeedback?, style: HUDStyle, layout: HUDLayout) {
        guard feedback != last || self.style != style || self.layout != layout else { return }
        self.style = style
        self.layout = layout
        last = feedback
        dismiss?.cancel()
        guard let feedback else { hide(); return }
        present(feedback.state)
        guard !feedback.persistent else { return }
        dismiss = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(feedback.state == .error ? 2200 : 1000)) }
            catch { return }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                self?.fade(to: 0)
                do { try await Task.sleep(for: .milliseconds(140)) }
                catch { return }
            }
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

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            for panel in panels { panel.animator().alphaValue = alpha }
        }
    }

    private func present(_ state: Indicator) {
        let screens = NSScreen.screens
        let label = HUDLabel(state: state, style: style)
        if panels.count != screens.count {
            hide()
            panels = screens.map { _ in
                let panel = NSPanel(contentRect: NSRect(origin: .zero, size: style.size),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                panel.level = .statusBar
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.animationBehavior = .none
                let view = NSHostingView(rootView: label)
                view.sizingOptions = []
                panel.contentView = view
                return panel
            }
        }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for (panel, screen) in zip(panels, screens) {
            if let view = panel.contentView as? NSHostingView<HUDLabel>,
               view.rootView.state != state || view.rootView.style != style {
                view.rootView = label
            }
            let origin = layout.origin(for: style.size, screen: screen.frame,
                                       visible: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
            // Keep AppKit's dark window outline off glass. Reserve transparent
            // space around the capsule for its own soft shadow.
            let frame = CGRect(origin: origin, size: style.size).insetBy(dx: -16, dy: -16)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible {
                panel.alphaValue = animate ? 0 : 1
                panel.orderFrontRegardless()
            } else if !animate {
                panel.alphaValue = 1
            }
        }
        if animate { fade(to: 1) }
    }
}
