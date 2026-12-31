import AppKit
import HoldMicCore

public enum MenuBarStyle: String, CaseIterable {
    case cornerDot, sideDot, rounded, underline, badge, outline

    public static let defaultStyle = Self.cornerDot

    public var title: String {
        switch self {
        case .cornerDot: return "Corner Dot"
        case .sideDot: return "Side Dot"
        case .rounded: return "Rounded"
        case .underline: return "Underline"
        case .badge: return "Badge"
        case .outline: return "Outline"
        }
    }

    // All states in the same style occupy exactly the same space.
    public var size: NSSize {
        NSSize(width: self == .rounded || self == .sideDot ? 26 : 20, height: 20)
    }
}

private extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

public extension Indicator {
    var statusImage: NSImage { statusImage(style: .defaultStyle) }

    func statusImage(style: MenuBarStyle, dark: Bool? = nil) -> NSImage {
        // Standby is a confirmed mute while Push to Talk waits for a press.
        let state: Indicator = self == .standby ? .muted : self
        let image = NSImage(size: style.size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = dark ?? (NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            context.saveGState()
            defer { context.restoreGState() }
            context.translateBy(x: bounds.midX, y: bounds.midY)
            state.drawStatus(in: context, style: style, dark: isDark)
            return true
        }
        // A menu bar can change appearance independently of the settings window.
        image.cacheMode = .never
        image.isTemplate = false
        image.accessibilityDescription = rawValue
        return image
    }
}

private extension Indicator {
    func accent(dark: Bool) -> NSColor? {
        switch self {
        case .live: return NSColor(rgb: dark ? 0x57E7BC : 0x008063)
        case .muted, .standby: return NSColor(rgb: dark ? 0xFF707D : 0xD62747)
        case .blocked: return NSColor(rgb: dark ? 0xFFC55A : 0xAD5700)
        case .error, .noDevice: return NSColor(rgb: dark ? 0xFF9862 : 0xBE4607)
        case .idle, .disabled: return nil
        }
    }

    func drawStatus(in context: CGContext, style: MenuBarStyle, dark: Bool) {
        let ink = NSColor(rgb: dark ? 0xF8FAFE : 0x192130)
        let color = accent(dark: dark)
        // In Badge, the exclamation mark carries the warning on its own.
        let errorBadge = style == .badge && self == .error
        // Keep white marks legible on the yellow warning badge and other bright accents.
        let background = errorBadge
            ? NSColor(rgb: dark ? 0xBB8D00 : 0xB58A00)
            : color?.blended(withFraction: dark ? 0.3 : 0, of: .black) ?? .systemGray

        func glyph(_ height: CGFloat, _ color: NSColor, x: CGFloat = 0, y: CGFloat = 0) {
            if self == .muted || self == .live || self == .idle || errorBadge {
                context.saveGState()
                context.translateBy(x: x, y: y)
                context.scaleBy(x: height / 18, y: height / 18)
                drawMicrophone(in: context, color: color)
                context.restoreGState()
                return
            }
            let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                .applying(.init(paletteColors: [color]))
            guard let shape = NSImage(systemSymbolName: self == .error ? "exclamationmark.triangle" : symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) else { return }
            let scale = min(height / shape.size.height, height / shape.size.width)
            let width = shape.size.width * scale
            let h = shape.size.height * scale
            shape.draw(in: CGRect(x: x - width / 2, y: y - h / 2, width: width, height: h))
        }

        switch style {
        case .cornerDot, .badge:
            let badge = style == .badge
            let dot = badge ? CGRect(x: 0, y: -8.5, width: 10, height: 10)
                            : CGRect(x: 3.5, y: 2.5, width: 6, height: 6)
            context.saveGState()
            if color != nil {
                // Cut out a transparent margin so the mark never merges with the glyph.
                context.addRect(context.boundingBoxOfClipPath)
                context.addEllipse(in: dot.insetBy(dx: -1, dy: -1))
                context.clip(using: .evenOdd)
            }
            glyph(18, ink, x: badge ? -2.5 : -1.5)
            context.restoreGState()
            if let color {
                (badge ? background : color).setFill()
                context.fillEllipse(in: dot)
                if badge { drawMark(in: context, at: CGPoint(x: dot.midX, y: dot.midY), ink: .white) }
            }
        case .sideDot:
            glyph(18, ink, x: -4.5)
            let dot = CGRect(x: 6, y: -3, width: 6, height: 6)
            if let color {
                color.setFill()
                context.fillEllipse(in: dot)
            } else {
                ink.withAlphaComponent(0.6).setStroke()
                context.setLineWidth(1.5)
                context.strokeEllipse(in: dot.insetBy(dx: 0.75, dy: 0.75))
            }
        case .rounded:
            background.setFill()
            NSBezierPath(roundedRect: CGRect(x: -12.5, y: -9, width: 25, height: 18),
                         xRadius: 5.5, yRadius: 5.5).fill()
            glyph(15, .white)
        case .underline:
            glyph(16, ink, y: 2)
            if let color {
                color.setFill()
                NSBezierPath(roundedRect: CGRect(x: -6, y: -9.5, width: 12, height: 2.5),
                             xRadius: 1.25, yRadius: 1.25).fill()
            }
        case .outline:
            switch self {
            case .live: drawOutline(in: context, color: NSColor(rgb: dark ? 0x52D88F : 0x087E43))
            case .muted: drawOutline(in: context, color: NSColor(rgb: dark ? 0xFF827E : 0xCC352F))
            case .blocked: drawOutline(in: context, color: color ?? ink)
            default: glyph(18, color ?? ink)
            }
        }
    }

    func drawOutline(in context: CGContext, color: NSColor) {
        color.setStroke()
        context.setLineWidth(1.4)
        context.setLineCap(.round)
        if self == .blocked {
            // Match the microphone's height and cradle width.
            let body = CGRect(x: -5.3, y: -7.3, width: 10.6, height: 8.6)
            context.move(to: CGPoint(x: -3, y: body.maxY))
            context.addArc(center: CGPoint(x: 0, y: 4.3), radius: 3,
                           startAngle: .pi, endAngle: 0, clockwise: true)
            context.addLine(to: CGPoint(x: 3, y: body.maxY))
            context.addPath(CGPath(roundedRect: body, cornerWidth: 2, cornerHeight: 2, transform: nil))
            context.move(to: CGPoint(x: 0, y: body.midY + 0.75))
            context.addLine(to: CGPoint(x: 0, y: body.midY - 0.75))
            context.strokePath()
            return
        }
        let capsule = CGRect(x: -3, y: -2.5, width: 6, height: 9.8)
        context.addPath(CGPath(roundedRect: capsule, cornerWidth: 3, cornerHeight: 3, transform: nil))
        context.move(to: CGPoint(x: -5.3, y: 0.5))
        context.addArc(center: CGPoint(x: 0, y: 0.5), radius: 5.3,
                       startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        context.move(to: CGPoint(x: 0, y: -4.8))
        context.addLine(to: CGPoint(x: 0, y: -7.3))
        context.move(to: CGPoint(x: -2.4, y: -7.3))
        context.addLine(to: CGPoint(x: 2.4, y: -7.3))
        if self == .muted {
            context.move(to: CGPoint(x: -7.3, y: 7.3))
            context.addLine(to: CGPoint(x: 7.3, y: -7.3))
        }
        context.strokePath()
    }

    // The same capsule and rounded cradle as the app icon, drawn on a 16 pt grid.
    func drawMicrophone(in context: CGContext, color: NSColor) {
        context.setLineCap(.round)
        context.setLineWidth(1.7)
        color.setStroke()
        color.setFill()
        if self == .muted {
            let slash = CGMutablePath()
            slash.move(to: CGPoint(x: -6.4, y: 6.4))
            slash.addLine(to: CGPoint(x: 6.4, y: -6.4))
            context.addPath(slash)
            context.strokePath()
            // Leave air on both sides of the slash, even over a colored background.
            context.addRect(CGRect(x: -10, y: -10, width: 20, height: 20))
            context.addPath(slash.copy(strokingWithWidth: 3.65, lineCap: .round, lineJoin: .round, miterLimit: 1))
            context.clip(using: .evenOdd)
        }
        context.move(to: CGPoint(x: -6, y: 1.1))
        context.addArc(center: CGPoint(x: 0, y: 0.25), radius: 6, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        context.addLine(to: CGPoint(x: 6, y: 1.1))
        context.move(to: CGPoint(x: 0, y: -5.75))
        context.addLine(to: CGPoint(x: 0, y: -7.3))
        context.strokePath()
        let capsule = CGRect(x: -3.8, y: -3.45, width: 7.6, height: 11.45)
        if self == .idle {
            context.setLineWidth(1.4)
            context.addPath(CGPath(roundedRect: capsule.insetBy(dx: 0.7, dy: 0.7),
                                   cornerWidth: 3.1, cornerHeight: 3.1, transform: nil))
            context.strokePath()
            return
        }
        context.addPath(CGPath(roundedRect: capsule, cornerWidth: 3.8, cornerHeight: 3.8, transform: nil))
        if self == .live {
            for x: CGFloat in [-2, 0, 2] {
                let height: CGFloat = x == 0 ? 5 : 2.6
                let slot = CGRect(x: x - 0.55, y: 2.25 - height / 2, width: 1.1, height: height)
                context.addPath(CGPath(roundedRect: slot, cornerWidth: 0.55, cornerHeight: 0.55, transform: nil))
            }
        }
        context.fillPath(using: .evenOdd)
    }

    func drawMark(in context: CGContext, at point: CGPoint, ink: NSColor) {
        context.translateBy(x: point.x, y: point.y)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(1.5)
        ink.setStroke()
        switch self {
        case .live:
            context.addLines(between: [CGPoint(x: -2.3, y: 0), CGPoint(x: -0.7, y: -1.7), CGPoint(x: 2.3, y: 1.7)])
        case .muted, .standby:
            context.addLines(between: [CGPoint(x: -2, y: 0), CGPoint(x: 2, y: 0)])
        case .blocked:
            for x: CGFloat in [-1.4, 1.4] {
                context.move(to: CGPoint(x: x, y: -1.9))
                context.addLine(to: CGPoint(x: x, y: 1.9))
            }
        case .error, .noDevice:
            context.addLines(between: [CGPoint(x: 0, y: 2.4), CGPoint(x: 0, y: -0.4)])
            context.strokePath()
            ink.setFill()
            context.fillEllipse(in: CGRect(x: -0.85, y: -3.3, width: 1.7, height: 1.7))
        case .idle, .disabled: break
        }
        context.strokePath()
    }
}
