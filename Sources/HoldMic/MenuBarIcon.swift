import SwiftUI
import HoldMicCore
import HoldMicMac

struct MenuBarIcon: Equatable {
    var style: MenuBarStyle = .defaultStyle
    var symbol: MenuBarSymbol = .microphone
    var motion: MenuBarMotion = .steady
    var frame: MenuBarFrame?
}

// AppKit drives one frame for the status item and every HUD, including on other displays.
// Updating it leaves the HUD's placement and dismissal timer alone.
@Observable
final class MenuBarFrame: Equatable {
    var phase: Double = 0

    static func == (lhs: MenuBarFrame, rhs: MenuBarFrame) -> Bool { lhs === rhs }
}

struct MenuBarIconView: View {
    let state: Indicator
    let icon: MenuBarIcon
    var dark: Bool? = nil
    var scale: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if state == .live && icon.motion != .steady && !reduceMotion {
            if let frame = icon.frame {
                image(motion: icon.motion, phase: frame.phase)
            } else {
                // Settings can preview Unmuted even when the microphone is muted.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                    let cycles = tick.date.timeIntervalSinceReferenceDate / MenuBarMotion.blinkPeriod
                    image(motion: icon.motion, phase: cycles.truncatingRemainder(dividingBy: 1))
                }
            }
        } else {
            image()
        }
    }

    private func image(motion: MenuBarMotion = .steady, phase: Double = 0) -> Image {
        // Fractional NSImage sizes soften the mic and badge at smaller HUD scales.
        let pixelHeight = icon.style.size.height * displayScale
        let alignedScale = (scale * pixelHeight).rounded() / pixelHeight
        return Image(nsImage: state.statusImage(style: icon.style, dark: dark ?? (scheme == .dark),
                                               symbol: icon.symbol, motion: motion, phase: phase, scale: alignedScale))
    }
}
