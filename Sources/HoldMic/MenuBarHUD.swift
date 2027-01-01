import SwiftUI
import HoldMicCore
import HoldMicMac

struct MenuBarHUD: View {
    let state: Indicator
    var pointerX: CGFloat?
    var icon = MenuBarIcon()
    var style: HUDStyle = .frostedGlass
    var scale: CGFloat = 1
    var preview = false
    @Environment(\.colorScheme) private var scheme

    private var dark: Bool {
        switch style {
        case .flat: return true
        case .frostedGlass: return false
        case .liquidGlass, .compactGlass: return scheme == .dark
        }
    }

    var body: some View {
        let size = style.size(at: scale, menuBar: true)
        let ratio = size.width / HUDLayout.menuBarSize.width
        let outline = MenuBarBubble(pointerX: pointerX ?? size.width / 2, ratio: ratio,
                                    roundedTip: style == .liquidGlass || style == .compactGlass)
        let content = MenuBarIconView(state: state, icon: icon, dark: dark, scale: 67 * ratio / icon.style.size.height)
            .padding(.top, outline.tipHeight)
            .frame(width: size.width, height: size.height)
        Group {
            switch style {
            case .flat, .frostedGlass:
                content.background {
                    HUDBackdrop(style: style, preview: preview, size: size, outline: outline)
                        .environment(\.colorScheme, dark ? .dark : .light)
                }
            case .liquidGlass, .compactGlass:
                content.hudGlass(in: outline)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + state.rawValue)
    }
}

private struct MenuBarBubble: Shape {
    let pointerX: CGFloat
    let ratio: CGFloat
    let roundedTip: Bool
    var tipHeight: CGFloat { 8 * ratio }

    func path(in rect: CGRect) -> Path {
        let body = rect.divided(atDistance: tipHeight, from: .minYEdge).remainder
        if roundedTip { return glassBubble(body: body) }
        // Overlap the rounded body slightly so the outline stays continuous near the corners.
        let base = min(max(pointerX, rect.minX + 28 * ratio), rect.maxX - 28 * ratio)
        var pointer = Path()
        pointer.move(to: CGPoint(x: base - 12.5 * ratio, y: body.minY + 2 * ratio))
        pointer.addLine(to: CGPoint(x: pointerX, y: rect.minY))
        pointer.addLine(to: CGPoint(x: base + 12.5 * ratio, y: body.minY + 2 * ratio))
        pointer.closeSubpath()
        return Path(roundedRect: body, cornerRadius: 24 * ratio, style: .circular).union(pointer)
    }

    private func glassBubble(body: CGRect) -> Path {
        // Taper the reflection smoothly into the top edge. Near a screen
        // edge, tuck the nearer shoulder into the corner without moving the tip.
        let radius = 21 * ratio
        let left = pointerX - 14 * ratio
        let right = pointerX + 14 * ratio
        let top = body.minY - tipHeight
        var tip = Path()
        tip.move(to: CGPoint(x: left, y: body.minY + max(0, body.minX + radius - left)))
        tip.addCurve(to: CGPoint(x: pointerX, y: top),
                     control1: CGPoint(x: pointerX - 8 * ratio, y: body.minY),
                     control2: CGPoint(x: pointerX - 4 * ratio, y: top))
        tip.addCurve(to: CGPoint(x: right, y: body.minY + max(0, right - body.maxX + radius)),
                     control1: CGPoint(x: pointerX + 4 * ratio, y: top),
                     control2: CGPoint(x: pointerX + 8 * ratio, y: body.minY))
        tip.addLine(to: CGPoint(x: pointerX, y: body.midY))
        tip.closeSubpath()
        return Path(roundedRect: body, cornerRadius: radius, style: .continuous).union(tip)
    }
}
