import HoldMicCore

func shortcutBehavior() {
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
