import AppKit
import HoldMicCore

public extension Indicator {
    // SF Symbols have different widths and baseline offsets. Give the status
    // button one alignment rect and center the artwork without stretching it.
    var statusImage: NSImage {
        let size = NSSize(width: 18, height: 18)
        guard let symbol = NSImage(systemSymbolName: symbol, accessibilityDescription: rawValue) else {
            return NSImage(size: size)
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
