import SwiftUI
import HoldMicCore
import HoldMicMac

struct HUDLabel: View {
    // Reserve the same space for the exterior shadow in the panel and the settings preview.
    static let shadowInsets = EdgeInsets(top: 16, leading: 20, bottom: 24, trailing: 20)

    let state: Indicator
    let style: HUDStyle
    var icon = MenuBarIcon()
    var feedback: Indicator?
    var preview = false
    var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var size: CGSize { style.size(at: scale) }

    var body: some View {
        Group {
            switch style {
            case .liquidGlass, .compactGlass: glassLabel
            case .flat, .frostedGlass: classicLabel
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("HoldMic " + statusTitle)
    }

    @ViewBuilder
    private var glassLabel: some View {
        let compact = style == .compactGlass
        HStack(spacing: 10 * scale) {
            MenuBarIconView(state: state, icon: icon, scale: 1.05 * scale)
                .frame(width: 23 * scale)
            if !compact { title }
            waveform.foregroundStyle(Color(nsColor: .labelColor))
        }
        .padding(.horizontal, compact ? 0 : 15 * scale)
        .frame(width: size.width, height: size.height)
        .hudGlass(in: Capsule(style: .circular))
    }

    private var classicLabel: some View {
        let dark = style == .flat
        return HStack(spacing: 5 * scale) {
            MenuBarIconView(state: state, icon: icon, dark: dark, scale: 1.05 * scale)
                .frame(width: 34 * scale, height: 34 * scale)

            title
                .tracking(-0.12 * scale)
                .foregroundStyle(style == .flat ? .white : Color(rgb: 0x151A2C))
            waveform.foregroundStyle(dark ? .white : Color(rgb: 0x151A2C))
        }
        .padding(.leading, 7 * scale)
        .padding(.trailing, 15 * scale)
        .frame(width: size.width, height: size.height)
        .background {
            HUDBackdrop(style: style, preview: preview, size: size, outline: Capsule(style: .circular))
                .environment(\.colorScheme, style == .flat ? .dark : .light)
        }
        .hudShadow(in: Capsule(), opacity: 0.14, radius: 4, y: 2)
    }

    var statusTitle: String {
        if state == .live && feedback == .error { return "Live · Error" }
        if state == .standby && feedback == .muted { return "Muted" }
        return state == .noDevice ? "No Mic" : state.rawValue
    }

    private var title: some View {
        Text(statusTitle)
            .font(.system(size: 15 * scale, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
    }

    private var waveform: some View {
        HUDWaveform(live: state == .live, animated: !reduceMotion && !preview)
            .scaleEffect(scale)
            .frame(width: 15 * scale, height: 22 * scale)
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
