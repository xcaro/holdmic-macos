import Foundation

public struct HUDLayout: Equatable {
    public enum Vertical: String, CaseIterable { case top, bottom }
    public enum Horizontal: String, CaseIterable { case left, center, right }

    public var vertical: Vertical
    public var horizontal: Horizontal

    public init(vertical: Vertical = .top, horizontal: Horizontal = .center) {
        self.vertical = vertical
        self.horizontal = horizontal
    }

    public static func load(from defaults: UserDefaults) -> Self {
        let vertical = defaults.string(forKey: "hudVertical").flatMap(Vertical.init(rawValue:))
        let horizontal = defaults.string(forKey: "hudHorizontal").flatMap(Horizontal.init(rawValue:))
        return Self(vertical: vertical ?? .top, horizontal: horizontal ?? .center)
    }

    public func save(to defaults: UserDefaults) {
        defaults.set(vertical.rawValue, forKey: "hudVertical")
        defaults.set(horizontal.rawValue, forKey: "hudHorizontal")
    }

    // AppKit uses global coordinates with Y increasing upwards. A side Dock
    // changes visibleFrame.midX but shouldn't shift the HUD off screen center.
    public func origin(for size: CGSize, screen: CGRect, visible: CGRect, safeTop: CGFloat) -> CGPoint {
        let margin: CGFloat = 16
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
