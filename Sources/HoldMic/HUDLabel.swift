import AppKit
import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDLabel: View {
    let state: Indicator
    let style: HUDStyle
    var preview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var compact: Bool { style == .compactGlass }
    private var frosted: Bool { style == .frostedGlass }

    private var accent: Color {
        switch state {
        case .live: return frosted ? Color(red: 0, green: 0.4, blue: 0.32) : Color(red: 0.4, green: 0.96, blue: 0.79)
        case .muted: return frosted ? Color(red: 0.71, green: 0.11, blue: 0.25) : Color(red: 1, green: 0.49, blue: 0.53)
        case .blocked: return frosted ? Color(red: 0.53, green: 0.28, blue: 0.01) : Color(red: 1, green: 0.81, blue: 0.45)
        default: return frosted ? Color(red: 0.64, green: 0.24, blue: 0.05) : Color(red: 1, green: 0.65, blue: 0.44)
        }
    }

    private var emblem: Color {
        switch state {
        case .live: return Color(red: 0.04, green: 0.72, blue: 0.56)
        case .muted: return Color(red: 0.98, green: 0.27, blue: 0.36)
        case .blocked: return Color(red: 0.93, green: 0.61, blue: 0.13)
        default: return Color(red: 0.9, green: 0.42, blue: 0.15)
        }
    }

    var body: some View {
        HStack(spacing: compact ? 10 : 5) {
            Image(systemName: state.symbol)
                .font(.system(size: compact ? 19 : 17, weight: .semibold))
                .foregroundStyle(style == .liquidGlass ? .white : accent)
                .frame(width: compact ? 23 : 34, height: compact ? 23 : 34)
                .background {
                    switch style {
                    case .flat: Circle().fill(accent.opacity(0.16))
                    case .frostedGlass: Circle().fill(.white.opacity(0.72))
                    case .liquidGlass:
                        Circle().fill(emblem.gradient)
                            .overlay(Circle().strokeBorder(.white.opacity(0.38)))
                            .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
                    case .compactGlass: EmptyView()
                    }
                }

            if !compact {
                Text(state == .noDevice ? "No Mic" : state.rawValue)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(frosted ? Color(red: 0.08, green: 0.1, blue: 0.17) : .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity)
            }
            HUDWaveform(live: state == .live, animated: !reduceMotion && !preview)
                .foregroundStyle(accent)
        }
        .padding(.leading, compact ? 0 : 7)
        .padding(.trailing, compact ? 0 : 15)
        .frame(width: style.size.width, height: style.size.height)
        .background { backdrop }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + state.rawValue)
    }

    @ViewBuilder private var backdrop: some View {
        if style == .flat || reduceTransparency {
            Capsule().fill(frosted ? Color(white: 0.94) : Color(red: 0.1, green: 0.106, blue: 0.135))
        } else if frosted {
            material
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Capsule().fill(.black.opacity(compact ? 0.32 : 0.18))
                    .glassEffect(.regular.tint(Color.black.opacity(compact ? 0.38 : 0.24)), in: Capsule())
                    .environment(\.colorScheme, .dark)
                    .overlay {
                        Capsule().strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.82), .white.opacity(0.13), .white.opacity(0.55)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
                    }
            } else {
                material
            }
            #else
            material
            #endif
        }
    }

    private var material: some View {
        ZStack {
            if preview {
                Capsule().fill(.thinMaterial)
            } else {
                // A separate, transparent NSPanel needs the desktop behind its window.
                HUDMaterial(style: style)
            }
            Capsule().fill(frosted ? .white.opacity(0.5) : .black.opacity(0.36))
            Capsule().strokeBorder(.white.opacity(frosted ? 0.58 : 0.36))
        }
        .environment(\.colorScheme, frosted ? .light : .dark)
    }
}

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
        view.material = frosted ? .popover : .hudWindow
        view.appearance = NSAppearance(named: frosted ? .aqua : .darkAqua)
        let radius = style.size.height / 2
        view.maskImage = NSImage(size: style.size, flipped: false) { bounds in
            NSColor.white.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            return true
        }
    }
}

private struct HUDWaveform: View {
    let live: Bool
    let animated: Bool

    var body: some View {
        Group {
            if live && animated {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { tick in
                    bars(at: tick.date.timeIntervalSinceReferenceDate)
                }
            } else {
                bars(at: nil)
            }
        }
        .frame(width: 15, height: 22)
    }

    // A decorative rhythm only. HoldMic never samples the input signal.
    private func bars(at time: TimeInterval?) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<3) { index in
                let height = [13.0, 20.0, 10.0][index]
                let scale = time.map { 0.7 + 0.3 * sin($0 * (7 + Double(index)) + Double(index)) } ?? 1
                Capsule().frame(width: 3, height: live ? height * scale : 3)
            }
        }
    }
}
