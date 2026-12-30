import AppKit
import HoldMicCore

public extension Indicator {
    // Keep one alignment rect so toggling cannot move neighboring menu items.
    var statusImage: NSImage {
        let size = NSSize(width: 18, height: 18)
        guard let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: rawValue) else {
            return NSImage(size: size)
        }
        if self == .muted {
            // The white slash stays legible against the same red on either menu bar.
            let style = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
                .applying(.init(paletteColors: [.white]))
            let mic = symbol.withSymbolConfiguration(style) ?? symbol
            let badge = NSImage(size: size, flipped: false) { bounds in
                NSColor(srgbRed: 0.86, green: 0.10, blue: 0.18, alpha: 1).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
                mic.draw(in: bounds.insetBy(dx: 2, dy: 1))
                return true
            }
            badge.isTemplate = false
            return badge
        }
        let image = NSImage(size: size, flipped: false) { bounds in
            let frame = NSRect(x: bounds.midX - symbol.size.width / 2,
                               y: bounds.midY - symbol.size.height / 2,
                               width: symbol.size.width, height: symbol.size.height)
            symbol.draw(in: frame)
            return true
        }
        image.isTemplate = true
        return image
    }
}
