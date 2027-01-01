import HoldMicCore
@testable import HoldMicMac

func presentationBehavior() {
    test("A10 Always show while live keeps Live and Error visible together") { f in
        f.io.inputs = both
        f.io.levels["b"] = [:]
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.alwaysShowHUDWhileLive = true
        m.send(.open)
        f.flush()
        try check(m.indicator == .live && m.hudFeedback?.state == .error)
        try check(m.hudFeedback?.persistent == true && m.presentation.feedback?.persistent == false)
        m.showHUD = false
        try check(m.hudFeedback == nil)
        m.showHUD = true
        m.alwaysShowHUDWhileLive = false
        try check(m.hudFeedback?.persistent == false)
        m.alwaysShowHUDWhileLive = true
        m.send(.mute)
        f.flush()
        try check(m.indicator == .error && m.hudFeedback?.persistent == false)
    }
    test("A1 a late open invalidates Muted even when the reversing mute is pending") { f in
        f.defaults.set(Mode.toggle.rawValue, forKey: "mode")
        let m = try f.launch()
        m.alwaysShowHUD = true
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
    test("U02 Always show keeps the HUD visible without creating sound cues") { f in
        let m = try f.launch(selected: [:])
        try check(!m.alwaysShowHUD && m.hudFeedback == nil)
        m.alwaysShowHUD = true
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
        m.alwaysShowHUD = false
        try check(m.hudFeedback == nil)
    }
    for saved in [false, true] {
        test("U03 Always show preserves the saved Live preference (\(saved))") { f in
            f.defaults.set(saved, forKey: "alwaysShowHUDWhileLive")
            let m = try f.launch()
            try check(m.alwaysShowHUDWhileLive == saved)
            m.alwaysShowHUD = true
            m.alwaysShowHUDWhileLive = !saved
            try check(m.alwaysShowHUDWhileLive && f.defaults.bool(forKey: "alwaysShowHUDWhileLive") == saved)
            m.showHUD = false
            try check(m.hudFeedback == nil)
            m.terminationReason = .userQuit
            m.stop()
            let next = try f.launch(selected: nil)
            try check(next.alwaysShowHUD && next.alwaysShowHUDWhileLive && next.hudFeedback == nil)
            next.showHUD = true
            try check(next.hudFeedback?.persistent == true)
            next.alwaysShowHUD = false
            try check(next.alwaysShowHUDWhileLive == saved && next.hudFeedback?.persistent == false)
            next.send(.open)
            f.flush()
            try check(next.hudFeedback?.persistent == saved)
        }
    }
}
