import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

@MainActor
final class MicrophoneHUD: NSObject {
    private let statusItem: NSStatusItem
    private var panels: [NSPanel] = []
    private var last: MicrophoneFeedback?
    private var style = HUDStyle.defaultStyle
    private var menuBarStyle = HUDStyle.defaultStyle
    private var layout = HUDLayout()
    private var icon = MenuBarIcon()
    private var indicator: Indicator = .idle
    private var dismiss: Task<Void, Never>?

    init(statusItem: NSStatusItem) {
        self.statusItem = statusItem
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if let window = statusItem.button?.window {
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(iconMoved),
                    name: name, object: window)
            }
        }
    }

    func update(_ feedback: MicrophoneFeedback?, indicator: Indicator, style: HUDStyle,
                menuBarStyle: HUDStyle, layout: HUDLayout, icon: MenuBarIcon) {
        // The menu can report Live even if another mic failed. Use its indicator
        // for the glyph and keep the confirmed feedback for timing and warnings.
        let changed = self.icon != icon || self.indicator != indicator || self.style != style ||
            self.menuBarStyle != menuBarStyle || self.layout != layout
        self.icon = icon
        self.indicator = indicator
        self.style = style
        self.menuBarStyle = menuBarStyle
        self.layout = layout
        guard feedback != last else {
            // A slider drag should only update a visible HUD, without restarting its timer.
            if changed { screensChanged() }
            return
        }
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
        present(last.state, repositioning: true)
    }

    @objc private func iconMoved() {
        if layout.followsMenuBarIcon { screensChanged() }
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

    private enum Content: View, Equatable {
        case menuBar(Indicator, pointerX: CGFloat, MenuBarIcon, HUDStyle, scale: CGFloat)
        case grid(Indicator, HUDStyle, MenuBarIcon, feedback: Indicator, scale: CGFloat)

        // AppKit pushes the entire window below the menu bar, including transparent pixels.
        // Keep the top inset within the pointer gap and leave more room for the shadow below.
        private var insets: EdgeInsets {
            switch self {
            case .menuBar: return EdgeInsets(top: HUDLayout.menuBarGap, leading: 20, bottom: 24, trailing: 20)
            case .grid: return EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16)
            }
        }

        func panelFrame(around rect: CGRect) -> CGRect {
            let pad = insets
            return CGRect(x: rect.minX - pad.leading, y: rect.minY - pad.bottom,
                          width: rect.width + pad.leading + pad.trailing, height: rect.height + pad.top + pad.bottom)
        }

        var body: some View {
            Group {
                switch self {
                case let .menuBar(state, pointerX, icon, style, scale):
                    MenuBarHUD(state: state, pointerX: pointerX, icon: icon, style: style, scale: scale)
                case let .grid(state, style, icon, feedback, scale):
                    HUDLabel(state: state, style: style, icon: icon, feedback: feedback, scale: scale)
                }
            }
            .padding(insets)
        }
    }

    private func placements(for feedback: Indicator) -> [(frame: CGRect, content: Content)] {
        // AppKit exposes one status button, even with menu bars on multiple displays.
        if layout.followsMenuBarIcon, statusItem.isVisible, let button = statusItem.button,
           !button.isHiddenOrHasHiddenAncestor, let window = button.window, window.isVisible,
           let screen = window.screen {
            let iconFrame = window.convertToScreen(button.convert(button.bounds, to: nil))
            if let placement = layout.menuBarPlacement(icon: iconFrame, screen: screen.frame, visible: screen.visibleFrame,
                                                       safeTop: screen.safeAreaInsets.top, style: menuBarStyle) {
                return [(placement.frame, .menuBar(indicator, pointerX: placement.pointerX, icon,
                                                   menuBarStyle, scale: layout.scale))]
            }
        }
        let size = style.size(at: layout.scale)
        return NSScreen.screens.map { screen in
            let origin = layout.origin(for: size, screen: screen.frame,
                                       visible: screen.visibleFrame, safeTop: screen.safeAreaInsets.top)
            return (CGRect(origin: origin, size: size), .grid(indicator, style, icon, feedback: feedback, scale: layout.scale))
        }
    }

    private func present(_ feedback: Indicator, repositioning: Bool = false) {
        let placements = placements(for: feedback)
        if panels.count != placements.count {
            hide()
            panels = placements.map { placement in
                let panel = NSPanel(contentRect: placement.frame,
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
                panel.level = .floating
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.animationBehavior = .none
                let view = NSHostingView(rootView: placement.content)
                view.sizingOptions = []
                panel.contentView = view
                return panel
            }
        }
        let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var shouldFadeIn = !repositioning
        for (panel, placement) in zip(panels, placements) {
            if let view = panel.contentView as? NSHostingView<Content>, view.rootView != placement.content {
                view.rootView = placement.content
            }
            let frame = placement.content.panelFrame(around: placement.frame)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if !panel.isVisible {
                shouldFadeIn = true
                panel.alphaValue = animate ? 0 : 1
                panel.orderFrontRegardless()
            } else if !animate {
                panel.alphaValue = 1
            }
        }
        if animate && shouldFadeIn { fade(to: 1) }
    }
}
