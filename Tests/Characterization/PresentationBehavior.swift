import HoldMicCore
import HoldMicMac

func presentationBehavior() {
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
}
