import AppKit
import SwiftUI
import HoldMicMac

// Flat and Frosted Glass share their sRGB colors with docs/HoldMic-HUD.html.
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

    var body: some View {
        if style == .flat || reduceTransparency {
            pill.fill(Color(rgb: style == .flat ? 0x1A1B22 : 0xF6F7FF))
                .shadow(color: Color(rgb: 0x100F24).opacity(0.11), radius: 5, y: 4)
        } else {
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
        }
    }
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
