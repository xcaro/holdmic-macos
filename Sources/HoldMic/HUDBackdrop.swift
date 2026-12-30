import AppKit
import SwiftUI
import HoldMicMac

// Keep the sRGB values in sync with docs/HoldMic-HUD.html.
extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct HUDBackdrop: View {
    let style: HUDStyle
    let preview: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let pill = Capsule(style: .circular)
    private var compact: Bool { style == .compactGlass }
    private var frosted: Bool { style == .frostedGlass }

    var body: some View {
        if style == .flat || reduceTransparency {
            pill.fill(Color(rgb: frosted ? 0xF6F7FF : 0x1A1B22))
                .shadow(color: Color(rgb: 0x100F24).opacity(0.11), radius: 5, y: 4)
        } else if frosted {
            ZStack {
                blur
                // The material already adds white when it blurs the desktop.
                pill.fill(Color(rgb: 0xF6F7FF).opacity(preview ? 0.58 : 0.66))
                    .shadow(color: Color(rgb: 0x11152C).opacity(0.18), radius: 9, y: 7)
                pill.strokeBorder(.white.opacity(0.51))
            }
        } else {
            glass
        }
    }

    // Use clear native glass for refraction and one translucent color wash.
    // Regular glass with an extra dark tint obscures the colors behind the panel.
    private var glass: some View {
        ZStack {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.clear, in: pill)
            } else {
                blur
            }
            #else
            blur
            #endif
            pill.fill(compact ? Color(rgb: 0x0B1126).opacity(0.54) : Color(rgb: 0x0B1027).opacity(0.32))
                .shadow(color: Color(rgb: 0x10122F).opacity(0.25), radius: 8, y: 5)
            pill.fill(LinearGradient(stops: [
                .init(color: .white.opacity(0.20), location: 0),
                .init(color: .white.opacity(0.024), location: 0.29),
                .init(color: Color(rgb: 0x171027).opacity(0.11), location: 0.76),
                .init(color: Color(rgb: 0xEFFAFF).opacity(0.21), location: 1)
            ], startPoint: UnitPoint(x: 0.45, y: -0.18), endPoint: UnitPoint(x: 0.55, y: 1.18)))
            pill.stroke(.white.opacity(0.38), lineWidth: 3)
                .blur(radius: 2)
                .clipShape(pill)
            pill.strokeBorder(LinearGradient(stops: [
                .init(color: .white.opacity(0.40), location: 0.01),
                .init(color: .white, location: 0.12),
                .init(color: .white.opacity(0.20), location: 0.29),
                .init(color: .white.opacity(0.13), location: 0.49),
                .init(color: .white.opacity(0.60), location: 0.71),
                .init(color: .white.opacity(0.93), location: 0.86),
                .init(color: .white.opacity(0.13), location: 0.97)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.1)
        }
    }

    @ViewBuilder private var blur: some View {
        if preview {
            pill.fill(.ultraThinMaterial)
                .environment(\.colorScheme, frosted ? .light : .dark)
        } else {
            HUDMaterial(style: style)
        }
    }
}

// A standalone transparent panel needs a behind-window blur. Inset the mask
// under the inner highlight so its antialiased edge never outlines the HUD.
private struct HUDMaterial: NSViewRepresentable {
    let style: HUDStyle

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        let frosted = style == .frostedGlass
        view.material = frosted ? .underWindowBackground : .hudWindow
        view.alphaValue = frosted ? 0.35 : 1
        view.appearance = NSAppearance(named: frosted ? .aqua : .darkAqua)
        guard view.maskImage?.size != style.size else { return }
        view.maskImage = NSImage(size: style.size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 1, dy: 1)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
            return true
        }
    }
}
