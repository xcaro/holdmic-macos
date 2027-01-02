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
}
