import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDLabel: View {
    let state: Indicator
    let style: HUDStyle
    var preview = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var compact: Bool { style == .compactGlass }

    private var hudScheme: ColorScheme {
        switch style {
        case .flat: return .dark
        case .frostedGlass: return .light
        case .liquidGlass, .compactGlass: return scheme
        }
    }

    private var palette: (accent: Color, deep: Color, orb: Color) {
        switch state {
        case .live: return (Color(rgb: 0x66F6C9), Color(rgb: 0x006651), Color(rgb: 0x11BF97))
        case .muted: return (Color(rgb: 0xFF7C87), Color(rgb: 0xB51C41), Color(rgb: 0xFA475C))
        case .blocked: return (Color(rgb: 0xFFCE73), Color(rgb: 0x884703), Color(rgb: 0xEC9B22))
        default: return (Color(rgb: 0xFFA76F), Color(rgb: 0xA43E0D), Color(rgb: 0xE66B25))
        }
    }

    private var accent: Color { hudScheme == .light ? palette.deep : palette.accent }
    private var textShadow: Color {
        style == .liquidGlass && hudScheme == .dark ? Color(rgb: 0x080918).opacity(0.31) : .clear
    }

    var body: some View {
        HStack(spacing: compact ? 10 : 5) {
            Group {
                if state == .muted || state == .live {
                    HUDMicrophone(muted: state == .muted)
                        .frame(width: compact ? 23 : 21, height: compact ? 23 : 21)
                } else {
                    Image(systemName: state == .error ? "exclamationmark.triangle" : state.symbol)
                        .font(.system(size: compact ? 19 : 17, weight: .semibold))
                }
            }
            .foregroundStyle(style == .liquidGlass ? .white : accent)
            .frame(width: compact ? 23 : 34, height: compact ? 23 : 34)
            .background {
                switch style {
                case .flat: Circle().fill(accent.opacity(0.16))
                case .frostedGlass: Circle().fill(.white.opacity(0.66))
                case .liquidGlass:
                    Circle().fill(palette.orb)
                        .overlay {
                            Circle().fill(RadialGradient(colors: [.white.opacity(0.33), .clear],
                                                         center: UnitPoint(x: 0.3, y: 0),
                                                         startRadius: 0, endRadius: 26))
                            Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.82), .clear,
                                                                           .black.opacity(0.09)],
                                                                startPoint: .top, endPoint: .bottom))
                        }
                        .shadow(color: Color(rgb: 0x161529).opacity(0.20), radius: 3.5, y: 2)
                case .compactGlass: EmptyView()
                }
            }

            if !compact {
                Text(state == .noDevice ? "No Mic" : state.rawValue)
                    .font(.system(size: 15, weight: .medium))
                    .tracking(-0.12)
                    .foregroundStyle(hudScheme == .light ? Color(rgb: 0x151A2C) : .white)
                    .shadow(color: textShadow, radius: 2, y: 1)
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
        .background {
            HUDBackdrop(style: style, preview: preview)
                .environment(\.colorScheme, hudScheme)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + state.rawValue)
    }
}

// The two microphone paths share the 24-point SVG grid in the HTML preview.
private struct HUDMicrophone: Shape {
    let muted: Bool

    func path(in rect: CGRect) -> Path {
        var body = Path()
        var stroke = Path()
        let center = CGPoint(x: 12, y: 11)
        if muted {
            body.move(to: CGPoint(x: 7.8, y: 4))
            body.addArc(center: CGPoint(x: 12, y: 5.6), radius: 4.5,
                        startAngle: .degrees(201), endAngle: .degrees(360), clockwise: false)
            body.addLine(to: CGPoint(x: 16.5, y: 12.7))
            body.closeSubpath()
            body.move(to: CGPoint(x: 7.5, y: 10.1))
            body.addArc(center: CGPoint(x: 12, y: 10.8), radius: 4.5,
                        startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
            body.addLine(to: CGPoint(x: 12.7, y: 15.3))
            body.closeSubpath()
            stroke.move(to: CGPoint(x: 3, y: 3))
            stroke.addLine(to: CGPoint(x: 21, y: 21))
            stroke.move(to: CGPoint(x: 20, y: 11))
            stroke.addArc(center: center, radius: 8, startAngle: .zero, endAngle: .degrees(25), clockwise: false)
        } else {
            body.addRoundedRect(in: CGRect(x: 7.5, y: 1.1, width: 9, height: 14),
                                cornerSize: CGSize(width: 4.5, height: 4.5))
        }
        stroke.move(to: CGPoint(x: 4, y: 11))
        stroke.addArc(center: center, radius: 8, startAngle: .degrees(180),
                      endAngle: .degrees(muted ? 61 : 0), clockwise: true)
        stroke.move(to: CGPoint(x: 12, y: 19))
        stroke.addLine(to: CGPoint(x: 12, y: 22))
        body.addPath(stroke.strokedPath(StrokeStyle(lineWidth: 2.05, lineCap: .round)))
        return body.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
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
