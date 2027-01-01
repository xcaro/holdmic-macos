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

extension View {
    @ViewBuilder
    func hudGlass(in shape: some Shape) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(.clear, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }
}

struct HUDBackdrop<Outline: Shape>: View {
    let style: HUDStyle
    let preview: Bool
    let size: CGSize
    let outline: Outline
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if style == .flat || reduceTransparency {
            outline.fill(Color(rgb: style == .flat ? 0x1A1B22 : 0xF6F7FF))
                .shadow(color: Color(rgb: 0x100F24).opacity(0.11), radius: 5, y: 4)
        } else {
            ZStack {
                if preview {
                    outline.fill(.ultraThinMaterial)
                } else {
                    let mask = outline.path(in: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1))
                    FrostedMaterial(size: size, mask: mask.cgPath)
                }
                // The material already adds white when it blurs the desktop.
                outline.fill(Color(rgb: 0xF6F7FF).opacity(preview ? 0.58 : 0.66))
                    .shadow(color: Color(rgb: 0x11152C).opacity(0.18), radius: 9, y: 7)
                outline.stroke(.white.opacity(0.51), lineWidth: 1)
            }
        }
    }
}

// A standalone transparent panel needs a behind-window blur. Inset the mask
// under the inner highlight so its antialiased edge never outlines the HUD.
private struct FrostedMaterial: NSViewRepresentable {
    let size: CGSize
    let mask: CGPath

    final class Coordinator {
        var mask: CGPath?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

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
        guard context.coordinator.mask != mask else { return }
        context.coordinator.mask = mask
        view.maskImage = NSImage(size: size, flipped: true) { _ in
            NSColor.white.setFill()
            NSBezierPath(cgPath: mask).fill()
            return true
        }
    }
}
