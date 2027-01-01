import HoldMicCore

@MainActor
func shortcutBehavior() {
    test("D8 shortcut status distinguishes a locked shortcut from a confirmed Block") { f in
        f.defaults.set(true, forKey: "blocked")
        f.io.rejected = [mute, gain]
        let m = try f.launch()
        try check(m.machine.intent == .blocked && !f.keys.listening && m.indicator == .error)
        try check(!m.shortcutStatus.contains("Blocked") && m.shortcutStatus.contains("Unblock"))
        try check(m.hudFeedback?.state == .error)
        f.io.rejected = []
        f.flush(one)
        try check(m.indicator == .blocked && m.shortcutStatus.contains("Blocked"))
        f.flush(empty)
        try check(m.indicator == .noDevice && !m.shortcutStatus.contains("Blocked"))
        m.send(.unblock)
        f.flush(one)
        try check(m.snapshot.audio == .muted && f.keys.listening)
    }
    for mode in Mode.allCases {
        test("K04 \(mode) timeout, stale release and a remembered block require a fresh press") { f in
            f.defaults.set(mode.rawValue, forKey: "mode")
            let m = try f.launch()
            f.keys.send(.down)
            f.flush()
            f.clock.advance(120)
            m.send(.timer)
            f.keys.send(.up)
            f.flush()
            try check(m.machine.pressedAt == nil && m.machine.deadline == nil)
            try check(m.snapshot.audio == .muted && m.presentation.feedback?.state == .muted)
            m.send(.block)
            f.flush()
            try check(m.indicator == .blocked && m.snapshot.dualMutedUIDs == ["a"])
            m.disableAndRestore()
            f.flush()
            m.send(.enable)
            f.flush()
            try check(m.indicator == .blocked && !f.keys.listening)
            f.io.writes = []
            m.send(.unblock)
            f.keys.send(.up)
            f.flush()
            try check(m.machine.target == .muted && m.snapshot.audio == .muted)
            try check(!f.io.writes.contains(.init("a", mute, 0)) && f.io.levels["a"]?[gain] == 0)
        }
    }
    test("K05 re-press cancels the pending mute and Secure Input invalidates the release") { f in
        let m = try f.launch()
        f.keys.send(.down)
        f.flush()
        f.keys.send(.up)
        f.clock.advance(0.10)
        f.keys.send(.down)
        f.clock.advance(0.10)
        m.send(.timer)
        f.flush()
        try check(m.machine.deadline == nil && m.indicator == .live)
        f.keys.interrupt("Secure Input")
        f.keys.send(.up)
        f.flush()
        try check(m.snapshot.audio == .muted && m.presentation.feedback?.state == .muted)
        f.keys.send(.down)
        f.flush()
        try check(m.shortcutIssue == "Secure Input" && f.io.levels["a"]?[mute] == 1)
    }
    for mode in Mode.allCases {
        test("K01 \(mode) down, release, interrupt and stale up") { _ in
            var m = TalkMachine(mode: mode)
            m.handle(.down, now: 1)
            try check(m.target == (mode == .pushToMute ? .muted : .live))
            m.handle(.up, now: 1.5, delay: 0.25)
            try check(m.target == .live)
            m.handle(.timer, now: 1.75)
            try check(m.target == (mode.talksWhileHeld ? .muted : .live))
            m.handle(.down, now: 2)
            m.handle(.interrupted, now: 2.1)
            m.handle(.up, now: 2.2)
            try check(m.target == .muted && m.pressedAt == nil && m.deadline == nil)
        }
    }
    test("K02 Hybrid solo tap and hold") { _ in
        var m = TalkMachine(mode: .hybrid)
        m.handle(.soloDown, now: 1)
        try check(m.target == .muted)
        m.handle(.up, now: 1.05)
        try check(m.target == .live)
        m.handle(.down, now: 2)
        m.handle(.up, now: 2.25)
        try check(m.target == .muted)
        m.handle(.down, now: 3)
        m.handle(.timer, now: 123)
        try check(m.target == .muted)
    }
    test("K03 shortcut cannot bypass Blocked") { _ in
        var m = TalkMachine(mode: .toggle, blocked: true)
        for e in [TalkMachine.Event.disable, .open, .down, .up, .enable] {
            m.handle(e, now: 1)
            try check(m.intent == .blocked)
        }
        m.handle(.unblock, now: 2)
        try check(m.target == .muted)
    }
}
