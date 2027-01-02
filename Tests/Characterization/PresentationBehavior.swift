import AppKit
import HoldMicCore
@testable import HoldMicMac

@MainActor
func presentationBehavior() {
    test("A10 While unmuted keeps Unmuted and Error visible together") { f in
        f.io.inputs = both
        f.io.levels["b"] = [:]
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.hudVisibility = .whileLive
        m.send(.open)
        f.flush()
        try check(m.indicator == .live && m.hudFeedback?.state == .error)
        try check(m.hudVisibility.rawValue == "While unmuted" && m.indicator.rawValue == "Unmuted")
        try check(m.hudFeedback?.persistent == true && m.presentation.feedback?.persistent == false)
        m.showHUD = false
        try check(m.hudFeedback == nil)
        m.showHUD = true
        m.hudVisibility = .auto
        try check(m.hudFeedback?.persistent == false)
        m.hudVisibility = .whileLive
        m.send(.mute)
        f.flush()
        try check(m.indicator == .error && m.hudFeedback?.persistent == false)
    }
    test("A1 a late open invalidates Muted even when the reversing mute is pending") { f in
        f.defaults.set(Mode.toggle.rawValue, forKey: "mode")
        let m = try f.launch()
        m.hudVisibility = .always
        m.send(.open)
        f.audio.synchronize() // The device opened, but main hasn't seen its snapshot yet.
        f.io.ignored = [mute, gain]
        m.send(.mute)
        f.flush()
        try check(f.io.levels["a"]?[mute] == 0 && m.snapshot.awaitingReadback)
        try check(m.indicator == .live || m.indicator == .error)
        try check(m.hudFeedback?.state != .muted && m.presentation.feedback?.state != .muted)
        f.io.ignored = []
        f.flush(one)
        try check(m.indicator == .muted && m.hudFeedback?.state == .muted)
    }
    test("U01 current readback and 60 ms grace") { _ in
        var m = TalkMachine(mode: .toggle)
        var p = MicrophonePresentation()
        var s = Snapshot()
        s.target = .muted
        s.audio = .muted
        p.update(machine: m, snapshot: s, now: 0)
        m.handle(.open, now: 1)
        p.update(machine: m, snapshot: s, now: 1)
        try check(p.indicator == .muted && p.deadline == 1.060)
        p.update(machine: m, snapshot: s, now: 1.061)
        try check(p.indicator == .error && p.feedback == nil)
        s.target = .live
        s.audio = .live
        p.update(machine: m, snapshot: s, now: 2)
        try check(p.feedback?.state == .live && p.indicator == .live)
        s.audio = .error(["read"])
        p.update(machine: m, snapshot: s, now: 3)
        try check(p.indicator == .error && p.feedback?.state == .error)
    }
    test("U02 Always keeps the HUD visible without creating sound cues") { f in
        let m = try f.launch(selected: [:])
        try check(m.hudVisibility == .auto && m.hudFeedback == nil)
        m.hudVisibility = .always
        try check(m.hudFeedback?.state == .idle && m.hudFeedback?.persistent == true)
        try check(m.presentation.feedback == nil)
        m.setControlled(m.snapshot.microphones[0], true)
        f.flush()
        try check(m.hudFeedback?.state == .muted && m.hudFeedback?.persistent == true)
        try check(m.presentation.feedback?.persistent == false)
        m.send(.open)
        f.flush()
        try check(m.hudFeedback?.state == .live && m.hudFeedback?.persistent == true)
        m.send(.block)
        f.flush()
        try check(m.hudFeedback?.state == .blocked && m.hudFeedback?.persistent == true)
        f.flush(empty)
        try check(m.hudFeedback?.state == .noDevice && m.hudFeedback?.persistent == true)
        f.flush(one)
        m.disableAndRestore()
        f.flush()
        try check(m.hudFeedback?.state == .disabled && m.presentation.feedback == nil)
        m.hudVisibility = .auto
        try check(m.hudFeedback == nil)
    }
    for saved in [false, true] {
        test("U03 Always preserves the previous visibility preference for older versions (\(saved))") { f in
            f.defaults.set(saved, forKey: "alwaysShowHUDWhileLive")
            let m = try f.launch()
            let original: HUDVisibility = saved ? .whileLive : .auto
            try check(m.hudVisibility == original)
            m.hudVisibility = .always
            try check(m.hudVisibility == .always && f.defaults.bool(forKey: "alwaysShowHUDWhileLive") == saved)
            m.showHUD = false
            try check(m.hudFeedback == nil)
            m.terminationReason = .userQuit
            m.stop()
            let next = try f.launch(selected: nil)
            try check(next.hudVisibility == .always && next.hudFeedback == nil)
            next.showHUD = true
            try check(next.hudFeedback?.persistent == true)
            next.terminationReason = .userQuit
            next.stop()
            // Turning off Always in an older version clears just this flag.
            f.defaults.set(false, forKey: "alwaysShowHUD")
            let restored = try f.launch(selected: nil)
            try check(restored.hudVisibility == original && restored.hudFeedback?.persistent == false)
            restored.send(.open)
            f.flush()
            try check(restored.hudFeedback?.persistent == saved)
        }
    }
    test("U04 each visibility choice updates a live HUD directly and survives reload") { f in
        f.defaults.set(Mode.toggle.rawValue, forKey: "mode")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        try check(m.hudVisibility == .auto && m.hudFeedback?.persistent == false)
        var updates = [HUDVisibility]()
        m.changed = { [unowned m] in updates.append(m.hudVisibility) }
        let choices: [HUDVisibility] = [.always, .whileLive, .always, .auto, .whileLive, .auto]
        for choice in choices {
            m.hudVisibility = choice
            try check(m.hudFeedback?.persistent == (choice != .auto))
            try check(HUDVisibility.load(from: f.defaults) == choice)
        }
        try check(updates == choices)
    }
    test("U05 the idle Outline mic shows two steady z’s and keeps its centered stand") { _ in
        for dark in [false, true] {
            let idle = Indicator.idle.statusImage(style: .outline, dark: dark)
            try check(idle.size == NSSize(width: 20, height: 20))
            let blink = Indicator.idle.statusImage(style: .outline, dark: dark, motion: .blink, phase: 0.75)
            try check(idle.tiffRepresentation == blink.tiffRepresentation)

            // Magnify the artwork to sample inside each stroke, clear of antialiased edges.
            let image = Indicator.idle.statusImage(style: .outline, dark: dark, scale: 4)
            guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else {
                throw Failure("Could not render the idle Outline microphone")
            }
            func alpha(_ x: CGFloat, _ y: CGFloat) -> CGFloat? {
                bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide) / 20),
                               y: Int(y * CGFloat(bitmap.pixelsHigh) / 20))?.alphaComponent
            }
            try check((alpha(10, 5.5) ?? 0) > 0.6 && (alpha(14.75, 1.25) ?? 0) > 0.6)
            try check(alpha(13, 5.9) == 0)
            try check((alpha(10, 16.9) ?? 0) > 0.6)
        }
    }
    for style in MenuBarStyle.allCases {
        test("U06 Disabled shows a single red slash in the capsule or badge (\(style.title))") { _ in
            for dark in [false, true] {
                let image = Indicator.disabled.statusImage(style: style, dark: dark, scale: 4)
                guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else {
                    throw Failure("Could not render the disabled \(style.title) icon")
                }
                let wave = Indicator.disabled.statusImage(style: style, dark: dark, symbol: .waveform, scale: 4)
                try check(wave.tiffRepresentation == data)
                func color(_ x: CGFloat, _ y: CGFloat) throws -> NSColor {
                    let pixel = bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide) / style.size.width),
                                               y: Int(y * CGFloat(bitmap.pixelsHigh) / style.size.height))
                    guard let color = pixel?.usingColorSpace(.sRGB) else { throw Failure("Missing pixel") }
                    return color
                }
                func checkRed(_ x: CGFloat, _ y: CGFloat) throws {
                    let red = try color(x, y)
                    try check(red.alphaComponent > 0.9)
                    try check(red.redComponent - max(red.greenComponent, red.blueComponent) > 0.5)
                }
                if style == .badge {
                    let ring: [(CGFloat, CGFloat)] = [(14.5, 10), (19, 14.5), (14.5, 19), (10, 14.5)]
                    let slash: [(CGFloat, CGFloat)] = [(12.5, 12.5), (14.5, 14.5), (16.5, 16.5)]
                    for (x, y) in ring + slash { try checkRed(x, y) }
                    try check(color(13, 16).alphaComponent == 0 && color(16, 13).alphaComponent == 0)
                    try check((0.55...0.65).contains(color(5, 6).alphaComponent))
                    continue
                }

                // The red stroke follows the idle capsule, with open space on both sides of the slash.
                let x = style.size.width / 2
                let y: CGFloat = style == .underline ? 5.65 : (style == .rounded ? 7.6 : 7)
                let radius: CGFloat = style == .underline || style == .rounded ? 2.4 : 3
                try checkRed(x - radius, y)
                try checkRed(x + radius, y)
                for d: CGFloat in [-1, 0, 1] { try checkRed(x + d, y + d) }
                try check(color(x - 1, y + 1).alphaComponent < 0.7 && color(x + 1, y - 1).alphaComponent < 0.7)
                let stand = try color(x, style == .underline ? 14.8 : (style == .rounded ? 16.5 : 18))
                try check(stand.alphaComponent > 0.5 && abs(stand.redComponent - stand.greenComponent) < 0.1)
            }
        }
    }
    for style in [MenuBarStyle.rounded, .badge] {
        test("U07 Muted and Standby show a red slash over a neutral symbol (\(style.title))") { _ in
            for dark in [false, true] {
                for symbol in MenuBarSymbol.allCases {
                    let muted = Indicator.muted.statusImage(style: style, dark: dark, symbol: symbol, scale: 4)
                    let standby = Indicator.standby.statusImage(style: style, dark: dark, symbol: symbol, scale: 4)
                    guard let data = muted.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) else {
                        throw Failure("Could not render the muted \(style.title) icon")
                    }
                    try check(standby.tiffRepresentation == data)

                    // Sample the diagonal and the mic or center waveform bar above it.
                    let x: CGFloat = style == .rounded ? 13 : 8
                    func color(at y: CGFloat) throws -> NSColor {
                        let pixel = bitmap.colorAt(x: Int(x * CGFloat(bitmap.pixelsWide) / style.size.width),
                                                   y: Int(y * CGFloat(bitmap.pixelsHigh) / style.size.height))
                        guard let color = pixel?.usingColorSpace(.sRGB) else { throw Failure("Missing pixel") }
                        return color
                    }
                    let slash = try color(at: style == .rounded ? 9.8 : 9.3)
                    try check(slash.alphaComponent > 0.9)
                    try check(slash.redComponent - max(slash.greenComponent, slash.blueComponent) > 0.5)
                    let body = try color(at: 5)
                    try check(body.alphaComponent > 0.9 && abs(body.redComponent - body.greenComponent) < 0.1)
                }
            }
        }
    }
}
