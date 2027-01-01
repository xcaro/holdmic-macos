import SwiftUI
import HoldMicCore
import HoldMicMac

struct SettingsPreview<Content: View>: View {
    @Binding var sample: Indicator
    var height: CGFloat = 119
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 8) {
            SettingsWallpaper()
                .overlay { content }
                .frame(height: height)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)

            HStack {
                Text("Preview")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Preview state", selection: $sample) {
                    ForEach(Indicator.allCases, id: \.self) { state in
                        Text(state == .noDevice ? "No Mic" : state.rawValue).tag(state)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            .padding(.horizontal, 2)
        }
    }
}

struct MenuBarPreview: View {
    let state: Indicator
    let icon: MenuBarIcon
    var hudStyle: HUDStyle?
    var hudScale: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    private static let barHeight: CGFloat = 28
    // Reserve space for the largest HUD so the slider stays under the pointer while dragging.
    static let hudPreviewHeight = barHeight + HUDLayout.menuBarGap +
        HUDStyle.flat.size(at: HUDLayout.scaleRange.upperBound, menuBar: true).height + 18

    var body: some View {
        let lightBar = scheme == .light
        HStack(spacing: 12) {
            Image(systemName: "apple.logo")
            Spacer(minLength: 8)
            MenuBarIconView(state: state, icon: icon)
                .frame(width: 26, height: Self.barHeight)
                .overlay(alignment: .top) {
                    if let hudStyle {
                        MenuBarHUD(state: state, icon: icon, style: hudStyle, scale: hudScale, preview: true)
                            .fixedSize()
                            .offset(y: Self.barHeight + HUDLayout.menuBarGap)
                    }
                }
            Image(systemName: "wifi")
            Image(systemName: "magnifyingglass")
            Text("Thu 9:41 AM")
                .monospacedDigit()
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(lightBar ? Color(rgb: 0x17151D) : .white)
        .padding(.horizontal, 12)
        .background(lightBar ? Color.white.opacity(0.88) : Color.black.opacity(0.28))
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct SettingsWallpaper: View {
    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .linearGradient(
                Gradient(colors: [Color(rgb: 0x545585), Color(rgb: 0xAC72A1), Color(rgb: 0xF3A68F)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)
            ))
            context.fill(Path(bounds), with: .radialGradient(
                Gradient(colors: [Color(rgb: 0xFFCD99).opacity(0.85), .clear]),
                center: CGPoint(x: size.width * 0.73, y: size.height * 0.63),
                startRadius: 2, endRadius: size.width * 0.40
            ))

            let ridges: [(Int, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0x8875A8, 0.39, 0.50, 0.43, 0.68, 0.34),
                (0x636197, 0.57, 0.42, 0.53, 0.78, 0.53),
                (0x464B82, 0.72, 0.54, 0.71, 0.85, 0.62),
                (0x303764, 0.85, 0.75, 0.82, 0.94, 0.76),
                (0x20284D, 0.98, 0.84, 0.88, 1.02, 0.91)
            ]
            for (color, left, firstPeak, middle, valley, right) in ridges {
                func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    CGPoint(x: size.width * x, y: size.height * y)
                }
                var ridge = Path()
                ridge.move(to: point(0, left))
                ridge.addQuadCurve(to: point(0.41, middle), control: point(0.16, firstPeak))
                ridge.addCurve(to: point(1, right), control1: point(0.63, valley), control2: point(0.80, right))
                ridge.addLine(to: point(1, 1))
                ridge.addLine(to: point(0, 1))
                ridge.closeSubpath()
                context.fill(ridge, with: .color(Color(rgb: color)))
            }
        }
    }
}
