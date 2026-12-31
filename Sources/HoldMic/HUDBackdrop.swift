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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private let pill = Capsule(style: .circular)
    private var compact: Bool { style == .compactGlass }

    var body: some View {
        if style == .flat || reduceTransparency {
            pill.fill(Color(rgb: scheme == .light ? 0xF6F7FF : 0x1A1B22))
                .shadow(color: Color(rgb: 0x100F24).opacity(0.11), radius: 5, y: 4)
        } else if style == .frostedGlass {
            ZStack {
                if preview {
                    pill.fill(.ultraThinMaterial)
                } else {
                    FrostedMaterial(size: style.size)
                }
                // The material already adds white when it blurs the desktop.
                pill.fill(Color(rgb: 0xF6F7FF).opacity(preview ? 0.58 : 0.66))
                    .shadow(color: Color(rgb: 0x11152C).opacity(0.18), radius: 9, y: 7)
                pill.strokeBorder(.white.opacity(0.51))
            }
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) { glass }
            #endif
        }
    }

    #if compiler(>=6.2)
    private var glassTint: Color {
        if scheme == .light {
            return Color(rgb: 0xF6F7FF).opacity(compact ? 0.76 : 0.66)
        }
        return compact ? Color(rgb: 0x0B1126).opacity(0.54) : Color(rgb: 0x0B1027).opacity(0.32)
    }

    // Use clear native glass for refraction and one translucent color wash.
    @available(macOS 26.0, *)
    private var glass: some View {
        ZStack {
            Color.clear.glassEffect(.clear, in: pill)
            pill.fill(glassTint)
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
    #endif
}

// A standalone transparent panel needs a behind-window blur. Inset the mask
// under the inner highlight so its antialiased edge never outlines the HUD.
private struct FrostedMaterial: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = .underWindowBackground
        view.alphaValue = 0.35
        view.appearance = NSAppearance(named: .aqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        guard view.maskImage?.size != size else { return }
        view.maskImage = NSImage(size: size, flipped: false) { bounds in
            let rect = bounds.insetBy(dx: 1, dy: 1)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
            return true
        }
    }
}
