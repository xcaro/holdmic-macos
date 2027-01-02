import AppKit
import HoldMicCore

public enum MenuBarStyle: String, CaseIterable, Sendable {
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

public enum MenuBarSymbol: String, CaseIterable {
    case microphone, waveform

    public var title: String { self == .microphone ? "Microphone" : "Waveform" }
}

public extension Indicator {
    var statusImage: NSImage { statusImage(style: .defaultStyle) }

    /// Phase is the fraction of one blink cycle. Scale changes the output size, not the stroke proportions.
    func statusImage(style: MenuBarStyle, dark: Bool? = nil, symbol: MenuBarSymbol = .microphone,
                     motion: MenuBarMotion = .steady, phase: Double = 0, scale: CGFloat = 1) -> NSImage {
        let size = NSSize(width: style.size.width * scale, height: style.size.height * scale)
        let image = NSImage(size: size, flipped: false) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = dark ?? (NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            context.saveGState()
            defer { context.restoreGState() }
            // Use the same top-left, 20 pt high coordinate system on the menu bar and the HUD.
            context.translateBy(x: bounds.minX, y: bounds.maxY)
            context.scaleBy(x: scale, y: -scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            StatusDrawing(context: context, state: self == .standby ? .muted : self, style: style,
                          symbol: symbol, dark: isDark, motion: self == .live ? motion : .steady,
                          phase: phase).draw()
            return true
        }
        // The active display's menu bar can change appearance independently of the app.
        image.cacheMode = .never
        image.isTemplate = false
        image.accessibilityDescription = rawValue
        return image
    }
}

private extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

private struct StatusDrawing {
    let context: CGContext
    let state: Indicator
    let style: MenuBarStyle
    let symbol: MenuBarSymbol
    let dark: Bool
    let motion: MenuBarMotion
    let phase: Double

    var ink: NSColor { NSColor(rgb: dark ? 0xFAFAFF : 0x17151D) }
    var paper: NSColor { NSColor(rgb: dark ? 0x181926 : 0xFFFFFF) }
    var red: NSColor { NSColor(rgb: dark ? 0xFF5365 : 0xDA1637) }
    var accent: NSColor {
        switch state {
        case .live: return red
        case .blocked: return NSColor(rgb: dark ? 0xFFCF5A : 0x985700)
        case .error: return NSColor(rgb: dark ? 0xFF9858 : 0xBB4400)
        default: return ink
        }
    }

    var blinkOff: Bool { motion == .blink && phase >= MenuBarMotion.blinkOnFraction }
    var intensity: CGFloat { blinkOff ? 0.14 : 1 }

    func liveMark(in background: CGPath, drawMark: () -> Void) {
        accent.setFill()
        if blinkOff {
            drawMark()
            return
        }

        // Isolate the cutout so it reveals the menu bar or HUD behind the red fill.
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        fill(background)
        context.setBlendMode(.destinationOut)
        drawMark()
        context.endTransparencyLayer()
    }

    func draw() {
        // Fade the composite, keeping overlaps between paths the same shade.
        let opacity: CGFloat
        switch state {
        case .idle, .noDevice: opacity = 0.72
        case .live where style == .outline: opacity = intensity
        default: opacity = 1
        }
        if state == .disabled {
            // Dim the stand and style decorations, keeping the red mark at full strength.
            context.setAlpha(0.6)
        } else if opacity < 1 {
            context.setAlpha(opacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        defer { if opacity < 1 { context.endTransparencyLayer() } }

        let dotted = state == .live || state == .error || state == .noDevice
        switch style {
        case .cornerDot where dotted:
            let center = CGPoint(x: 16.45, y: 4.15)
            glyph(ink, x: 8.55, scale: 0.96, excluding: circle(center, 4.5))
            dot(center)
        case .sideDot:
            let wave = symbol == .waveform && (state == .live || state == .muted)
            let x: CGFloat = wave ? 9.2 : (dotted || state == .muted ? 9.95 : 13)
            glyph(dotted ? ink : accent, x: x, scale: wave ? 0.91 : 0.97)
            let center = CGPoint(x: 22.5, y: 10)
            if dotted {
                dot(center)
            } else if state == .muted {
                ink.withAlphaComponent(0.72).setStroke()
                stroke(circle(center, 2.47), width: 1.45)
            }
        case .rounded where state == .blocked:
            glyph(accent, x: 13, scale: 0.98)
        case .rounded:
            let plate = rounded(0.35, 1, 25.3, 18, 5.65)
            if state == .live {
                liveMark(in: plate) { glyph(accent, x: 13, scale: 0.795) }
            } else {
                (state == .error ? accent : NSColor(rgb: dark ? 0x525569 : 0xC4C5D2)).setFill()
                fill(plate)
                glyph(state == .error ? paper : ink, x: 13, scale: 0.795)
            }
        case .underline:
            glyph(state == .live ? ink : accent, y: 8.15, scale: 0.817)
            let colored = state == .live || state == .blocked || state == .error
            accent.withAlphaComponent(colored ? intensity : 0.54).setFill()
            fill(rounded(3.6, 16.95, 12.8, 2.55, 1.275))
        case .badge where state != .idle:
            badge()
        default:
            glyph(accent)
        }
    }

    func dot(_ center: CGPoint) {
        accent.withAlphaComponent(intensity).setFill()
        fill(circle(center, 3.28))
    }

    func glyph(_ color: NSColor, x: CGFloat = 10, y: CGFloat = 10, scale: CGFloat = 1,
               excluding gap: CGPath? = nil, plainMic: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        if let gap { exclude(gap) }
        context.translateBy(x: x, y: y)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -10, y: -10)
        color.set()
        if plainMic {
            microphone(plain: true)
            return
        }
        if state == .muted {
            let slash = CGMutablePath()
            slash.move(to: CGPoint(x: 2.74, y: 2.47))
            slash.addLine(to: CGPoint(x: 17.26, y: 17.05))
            if style == .rounded || style == .badge { red.setStroke() }
            stroke(slash, width: 1.9)
            color.setStroke()
            exclude(slash.copy(strokingWithWidth: 3.94, lineCap: .round, lineJoin: .round, miterLimit: 1))
        }
        switch state {
        case .blocked: lock()
        case .disabled, .noDevice, .error: microphone()
        default:
            if symbol == .waveform { waveform() }
            else { microphone() }
        }
    }

    func microphone(plain: Bool = false) {
        let cradle = CGMutablePath()
        cradle.move(to: CGPoint(x: 3.55, y: 8.65))
        cradle.addArc(center: CGPoint(x: 10, y: 9.1), radius: 6.45, startAngle: .pi,
                       endAngle: style == .badge && state != .idle ? 0.4 * .pi : 0, clockwise: true)
        if style != .badge || state == .idle { cradle.addLine(to: CGPoint(x: 16.45, y: 8.65)) }
        cradle.move(to: CGPoint(x: 10, y: 15.55))
        cradle.addLine(to: CGPoint(x: 10, y: 18.2))
        cradle.move(to: CGPoint(x: 7.65, y: 18.2))
        cradle.addLine(to: CGPoint(x: 12.35, y: 18.2))
        stroke(cradle, width: 1.7)

        let outline = style == .outline
        if outline && state == .idle {
            sleepingCapsule()
            return
        }
        if state == .idle || state == .disabled || (outline && state == .muted) {
            let capsule = rounded(7.02, 1.87, 5.96, 10.16, 2.98)
            if state == .disabled && !plain {
                disabledMark(capsule, offset: 2.88, width: 1.64)
            } else {
                stroke(capsule, width: 1.64)
            }
            return
        }

        // Cut the mark out of a solid capsule. On Outline, draw it inside the hollow center.
        let path = CGMutablePath()
        if outline {
            stroke(rounded(6.36, 1.69, 7.28, 10.52, 3.64), width: 1.28)
        } else {
            path.addPath(rounded(6.2, 1.05, 7.6, 11.8, 3.8))
        }
        if !plain {
            switch state {
            case .live:
                let gap: CGFloat = outline ? 1.85 : 2
                let width: CGFloat = outline ? 1.04 : 1.16
                for i in -1...1 {
                    let height: CGFloat = i == 0 ? 5.25 : 2.85
                    path.addPath(rounded(10 + CGFloat(i) * gap - width / 2, 6.65 - height / 2,
                                         width, height, width / 2))
                }
            case .noDevice: path.addPath(question(compact: outline))
            case .error:
                path.addPath(outline ? rounded(9.17, 3.3, 1.66, 4.14, 0.83) : rounded(9.08, 2.82, 1.84, 5.04, 0.92))
                path.addPath(circle(CGPoint(x: 10, y: outline ? 9.54 : 10.05), outline ? 0.95 : 1.04))
            default: break
            }
        }
        fill(path)
    }

    func sleepingCapsule() {
        // Open the upper-right corner for the two z's without shifting the mic.
        let capsule = CGMutablePath()
        capsule.move(to: CGPoint(x: 12.98, y: 7))
        capsule.addArc(center: CGPoint(x: 10, y: 9.05), radius: 2.98,
                       startAngle: 0, endAngle: .pi, clockwise: false)
        capsule.addArc(center: CGPoint(x: 10, y: 4.85), radius: 2.98,
                       startAngle: .pi, endAngle: 1.5 * .pi + asin(0.65 / 2.98), clockwise: false)
        stroke(capsule, width: 1.64)

        func z(in box: CGRect, weight: CGFloat) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: box.minX, y: box.minY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.minY))
            path.addLine(to: CGPoint(x: box.minX, y: box.maxY))
            path.addLine(to: CGPoint(x: box.maxX, y: box.maxY))
            stroke(path, width: weight)
        }
        z(in: CGRect(x: 9, y: 5.5, width: 2, height: 2.5), weight: 1)
        z(in: CGRect(x: 13, y: 1.25, width: 3.5, height: 3.5), weight: 1.25)
    }

    func waveform() {
        let heights: [CGFloat]
        switch state {
        case .idle: heights = [2.2, 5.4, 8, 5.4, 2.2]
        default: heights = style == .badge ? [5.7, 12.5, 17, 13] : [5.7, 12.5, 17, 9.6, 4.3]
        }
        for (index, height) in heights.enumerated() {
            let x = 2.1 + 3.95 * CGFloat(index)
            if style == .outline && state != .idle && index == 2 {
                stroke(rounded(x - 1.03, 10 - height / 2 + 0.56, 2.06, height - 1.12, 1.03), width: 1.08)
            } else {
                fill(rounded(x - 1.1, 10 - height / 2, 2.2, height, 1.1))
            }
        }
    }

    func badge() {
        let special = state != .live && state != .muted
        let center = special ? CGPoint(x: 14.55, y: 14.45) : CGPoint(x: 15.08, y: 14.6)
        let disk = circle(center, special ? 5.25 : 4.84)
        glyph(ink, x: special ? 7.85 : 8.1, y: 9.6, scale: 0.94,
              excluding: circle(center, special ? 6.3 : 5.86), plainMic: special)
        switch state {
        case .live:
            liveMark(in: disk) {
                for (x, height): (CGFloat, CGFloat) in [(12.7, 2), (15.08, 5.2), (17.46, 3)] {
                    fill(rounded(x - 0.675, center.y - height / 2 - 0.675, 1.35, height + 1.35, 0.675))
                }
            }
        case .muted, .standby:
            ink.setFill()
            fill(disk)
            paper.setFill()
            fill(rounded(12.35, 13.85, 5.46, 1.5, 0.75))
        case .blocked:
            NSColor(rgb: dark ? 0xFFD261 : 0xFFBD30).setFill()
            fill(disk)
            NSColor(rgb: 0x332308).set()
            lock(small: true)
        case .error:
            NSColor(rgb: dark ? 0xFF924B : 0xD44A09).setFill()
            fill(disk)
            paper.setFill()
            fill(rounded(13.64, 10.83, 1.82, 4.46, 0.91))
            fill(circle(CGPoint(x: 14.55, y: 17.07), 1.01))
        case .noDevice:
            ink.setFill()
            fill(disk)
            paper.setFill()
            context.translateBy(x: 4.55, y: 7.47)
            fill(question(compact: false))
        case .disabled:
            disabledMark(circle(center, 4.5), offset: 4.5 / sqrt(2), width: 1.5)
        case .idle: break
        }
    }

    func lock(small: Bool = false) {
        let shackle = CGMutablePath()
        let center = small ? CGPoint(x: 14.55, y: 12.84) : CGPoint(x: 10, y: 6)
        let radius: CGFloat = small ? 1.83 : 3.9
        let bottom: CGFloat = small ? 14.1 : 8
        shackle.move(to: CGPoint(x: center.x - radius, y: bottom))
        shackle.addArc(center: center, radius: radius, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        shackle.addLine(to: CGPoint(x: center.x + radius, y: bottom))
        stroke(shackle, width: small ? 1.27 : 2)
        let body = CGMutablePath()
        if small {
            body.addPath(rounded(11.55, 13.4, 6, 4.54, 1.08))
            body.addPath(rounded(13.96, 14.64, 1.18, 2.06, 0.59))
        } else {
            body.addPath(rounded(3.35, 7.3, 13.3, 10.9, 2.55))
            let head = circle(CGPoint(x: 10, y: 11.6), 1.31)
            body.addPath(head.union(rounded(9.16, 11.8, 1.68, 3.5, 0.84)))
        }
        fill(body)
    }

    func disabledMark(_ outline: CGPath, offset: CGFloat, width: CGFloat) {
        let bounds = outline.boundingBox
        let mark = CGMutablePath()
        mark.addPath(outline)
        mark.move(to: CGPoint(x: bounds.midX - offset, y: bounds.midY - offset))
        mark.addLine(to: CGPoint(x: bounds.midX + offset, y: bounds.midY + offset))
        context.setAlpha(1)
        red.setStroke()
        stroke(mark, width: width)
    }

    func question(compact: Bool) -> CGPath {
        let hook = CGMutablePath()
        if compact {
            hook.move(to: CGPoint(x: 8.57, y: 5.35))
            hook.addCurve(to: CGPoint(x: 11.5, y: 5.29), control1: CGPoint(x: 8.78, y: 3.44),
                          control2: CGPoint(x: 11.5, y: 3.56))
            hook.addCurve(to: CGPoint(x: 10, y: 7.67), control1: CGPoint(x: 11.5, y: 6.48),
                          control2: CGPoint(x: 10, y: 6.5))
        } else {
            hook.move(to: CGPoint(x: 8.17, y: 5.06))
            hook.addCurve(to: CGPoint(x: 11.86, y: 5.03), control1: CGPoint(x: 8.42, y: 2.77),
                          control2: CGPoint(x: 11.86, y: 2.86))
            hook.addCurve(to: CGPoint(x: 10, y: 7.7), control1: CGPoint(x: 11.86, y: 6.53),
                          control2: CGPoint(x: 10, y: 6.55))
        }
        let mark = CGMutablePath()
        mark.addPath(hook.copy(strokingWithWidth: compact ? 1.3 : 1.57, lineCap: .round, lineJoin: .round, miterLimit: 1))
        mark.addPath(circle(CGPoint(x: 10, y: compact ? 9.94 : 10.22), compact ? 0.89 : 1))
        return mark
    }

    func circle(_ center: CGPoint, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius),
               transform: nil)
    }

    func rounded(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: width, height: height),
               cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func fill(_ path: CGPath) {
        context.addPath(path)
        context.fillPath(using: .evenOdd)
    }

    func stroke(_ path: CGPath, width: CGFloat) {
        context.setLineWidth(width)
        context.addPath(path)
        context.strokePath()
    }

    func exclude(_ path: CGPath) {
        context.addRect(context.boundingBoxOfClipPath.insetBy(dx: -1, dy: -1))
        context.addPath(path)
        context.clip(using: .evenOdd)
    }
}
