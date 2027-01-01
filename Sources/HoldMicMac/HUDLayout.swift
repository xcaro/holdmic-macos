import Foundation

public struct HUDLayout: Equatable {
    public enum Vertical: String, CaseIterable { case top, bottom }
    public enum Horizontal: String, CaseIterable { case left, center, right }

    public var vertical: Vertical
    public var horizontal: Horizontal
    public var followsMenuBarIcon = false
    public static let scaleRange: ClosedRange<CGFloat> = 0.6...1.5
    public var scale: CGFloat = 1

    public init(vertical: Vertical = .top, horizontal: Horizontal = .center) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    public static func load(from defaults: UserDefaults) -> Self {
        let vertical = defaults.string(forKey: "hudVertical").flatMap(Vertical.init(rawValue:))
        let horizontal = defaults.string(forKey: "hudHorizontal").flatMap(Horizontal.init(rawValue:))
        var layout = Self(vertical: vertical ?? .top, horizontal: horizontal ?? .center)
        layout.followsMenuBarIcon = defaults.bool(forKey: "hudFollowsMenuBarIcon")
        if let saved = defaults.object(forKey: "hudScale") as? Double, scaleRange.contains(saved) {
            layout.scale = saved
        }
        return layout
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(vertical.rawValue, forKey: "hudVertical")
        defaults.set(horizontal.rawValue, forKey: "hudHorizontal")
        defaults.set(followsMenuBarIcon, forKey: "hudFollowsMenuBarIcon")
        defaults.set(Double(scale), forKey: "hudScale")
    }

    // The 112 × 99 pt body has an 8 pt pointer above it.
    public static let menuBarSize = CGSize(width: 112, height: 107)
    public static let menuBarGap: CGFloat = 11
    private let margin: CGFloat = 16

    // Keep the last grid position as a fallback when the icon is hidden.
    public func menuBarPlacement(icon: CGRect, screen: CGRect, visible: CGRect,
                                 safeTop: CGFloat, style: HUDStyle = .defaultStyle) -> (frame: CGRect, pointerX: CGFloat)? {
        guard followsMenuBarIcon, !icon.isEmpty,
              screen.contains(CGPoint(x: icon.midX, y: icon.midY)) else { return nil }
        let size = style.size(at: scale, menuBar: true)
        let left = (visible.minX + margin).rounded(.up)
        let right = (visible.maxX - margin - size.width).rounded(.down)
        let x = min(max((icon.midX - size.width / 2).rounded(), left), right)
        let top = min(icon.minY, visible.maxY, screen.maxY - safeTop)
        let y = (top - Self.menuBarGap - size.height).rounded(.down)
        let inset = 16 * size.width / Self.menuBarSize.width
        let pointerX = min(max(icon.midX - x, inset), size.width - inset)
        return (CGRect(origin: CGPoint(x: x, y: y), size: size), pointerX)
    }

    // AppKit uses global coordinates with Y increasing upwards. A side Dock
    // changes visibleFrame.midX but shouldn't shift the HUD off screen center.
    public func origin(for size: CGSize, screen: CGRect, visible: CGRect, safeTop: CGFloat) -> CGPoint {
        let x: CGFloat
        switch horizontal {
        case .left: x = (visible.minX + margin).rounded(.up)
        case .center: x = (screen.midX - size.width / 2).rounded()
        case .right: x = (visible.maxX - margin - size.width).rounded(.down)
        }
        let top = min(visible.maxY, screen.maxY - safeTop)
        let y = vertical == .top ? (top - margin - size.height).rounded(.down)
                                 : (visible.minY + margin).rounded(.up)
        return CGPoint(x: x, y: y)
    }
}
