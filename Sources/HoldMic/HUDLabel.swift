import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDLabel: View {
    let state: Indicator
    let style: HUDStyle
    var preview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch style {
            case .liquidGlass, .compactGlass: glassLabel
            case .flat, .frostedGlass: classicLabel
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + state.rawValue)
    }

    @ViewBuilder
    private var glassLabel: some View {
        let compact = style == .compactGlass
        let content = HStack(spacing: 10) {
            Image(systemName: state.symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(symbolColor)
                .frame(width: 23)
            if !compact { title }
            waveform.foregroundStyle(Color(nsColor: .labelColor))
        }
        .padding(.horizontal, compact ? 0 : 15)
        .frame(width: style.size.width, height: style.size.height)

        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.glassEffect(.clear, in: .capsule)
        } else {
            content.background(.regularMaterial, in: .capsule)
        }
        #else
        content.background(.regularMaterial, in: .capsule)
        #endif
    }

    private var classicLabel: some View {
        HStack(spacing: 5) {
            Group {
                if state == .muted || state == .live {
                    HUDMicrophone(muted: state == .muted)
                        .frame(width: 21, height: 21)
                } else {
                    Image(systemName: state == .error ? "exclamationmark.triangle" : state.symbol)
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .foregroundStyle(accent)
            .frame(width: 34, height: 34)
            .background(style == .flat ? accent.opacity(0.16) : .white.opacity(0.66), in: Circle())

            title
                .tracking(-0.12)
                .foregroundStyle(style == .flat ? .white : Color(rgb: 0x151A2C))
            waveform.foregroundStyle(accent)
        }
        .padding(.leading, 7)
        .padding(.trailing, 15)
        .frame(width: style.size.width, height: style.size.height)
        .background {
            HUDBackdrop(style: style, preview: preview)
                .environment(\.colorScheme, style == .flat ? .dark : .light)
        }
    }

    private var title: some View {
        Text(state == .noDevice ? "No Mic" : state.rawValue)
            .font(.system(size: 15, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity)
    }

    private var waveform: some View {
        HUDWaveform(live: state == .live, animated: !reduceMotion && !preview)
    }

    private var symbolColor: Color {
        switch state {
        case .live: return .green
        case .muted: return .red
        case .blocked: return .yellow
        default: return .orange
        }
    }

    private var accent: Color {
        let flat = style == .flat
        switch state {
        case .live: return Color(rgb: flat ? 0x66F6C9 : 0x006651)
        case .muted: return Color(rgb: flat ? 0xFF7C87 : 0xB51C41)
        case .blocked: return Color(rgb: flat ? 0xFFCE73 : 0x884703)
        default: return Color(rgb: flat ? 0xFFA76F : 0xA43E0D)
        }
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
