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
        let outline = MenuBarBubble(pointerX: pointerX ?? size.width / 2, ratio: ratio)
        let content = MenuBarIconView(state: state, icon: icon, dark: dark, scale: 67.0 / 20 * ratio)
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
    var tipHeight: CGFloat { 8 * ratio }

    func path(in rect: CGRect) -> Path {
        let body = rect.divided(atDistance: tipHeight, from: .minYEdge).remainder
        // Overlap the rounded body slightly so the outline stays continuous near the corners.
        let base = min(max(pointerX, rect.minX + 28 * ratio), rect.maxX - 28 * ratio)
        var pointer = Path()
        pointer.move(to: CGPoint(x: base - 12.5 * ratio, y: body.minY + 2 * ratio))
        pointer.addLine(to: CGPoint(x: pointerX, y: rect.minY))
        pointer.addLine(to: CGPoint(x: base + 12.5 * ratio, y: body.minY + 2 * ratio))
        pointer.closeSubpath()
        return Path(roundedRect: body, cornerRadius: 24 * ratio, style: .circular).union(pointer)
    }
}
