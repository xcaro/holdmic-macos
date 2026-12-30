import CoreGraphics

public enum HUDLayout {
    // AppKit uses global coordinates with Y increasing upwards. A side Dock
    // changes visibleFrame.midX but shouldn't shift the HUD off screen center.
    public static func origin(for size: CGSize, screen: CGRect, visible: CGRect, safeTop: CGFloat) -> CGPoint {
        let top = min(visible.maxY, screen.maxY - safeTop)
        return CGPoint(x: (screen.midX - size.width / 2).rounded(),
                       y: (top - 16 - size.height).rounded(.down))
    }
}
