import Foundation
import HoldMicCore
import HoldMicMac

@MainActor
func lifecycleBehavior() {
    test("P-01 recovery on startup") { f in
        _ = try f.engine().reconcile(one, selectedUIDs: ["a"], target: .muted)
        try RecoveryLog(url: f.file).update {
            $0.enabled = true
            $0.lifecycle = .active
            $0.selectedUIDs = ["a"]
        }
        let m = try f.launch()
        try check(m.recovering && m.enabled && !f.defaults.bool(forKey: "disabled"))
        try check(f.io.levels["a"]?[mute] == 1 && !f.keys.listening)
        for event in [TalkMachine.Event.open, .down, .soloDown, .up, .enable] { m.send(event) }
        f.flush()
        try check(m.machine.target == .muted && !f.io.writes.contains(.init("a", mute, 0)))
        m.continueRecovery()
        f.flush()
        try check(!m.recovering && f.keys.listening && m.snapshot.audio == .muted)
    }
    test("P-02 system termination") { f in
        let m = try f.launch()
        try check(m.snapshot.audio == .muted && f.observer.watched == ["a"])
        m.terminationReason = .shutdown
        m.stop()
        try check(f.io.levels["a"]?[mute] == 0)
        try check(try f.engine().pendingUIDs.isEmpty)
    }
    test("P-03 & P-06 one of two unmuted inputs reconnects") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live)
        f.flush(one)
        f.io.writes = []
        f.flush(both)
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        try check(m.snapshot.audio == .mixed && m.indicator == .live && m.snapshot.mixedSummary == "1 Unmuted · 1 Muted")
        try check(f.io.writes == [.init("b", mute, 1)])
        m.send(.open)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .live, "b": .live] && f.io.writes.last == .init("b", mute, 0))
    }
    test("P-04 offline deselect and reconnect") { f in
        let m = try f.launch()
        f.flush(empty)
        m.setControlled(m.snapshot.microphones[0], false)
        f.flush()
        try check(m.snapshot.selection.uids.isEmpty && m.snapshot.pendingRestores == 1)
        f.flush(one)
        try check(f.io.levels["a"]?[mute] == 1)
        f.clock.advance(0.2)
        f.flush(one)
        try check(m.snapshot.waiting == ["a"] && m.snapshot.microphones[0].badges.contains("Waiting for restore"))
        m.restoreWaiting("a")
        f.flush()
        try check(m.snapshot.pendingRestores == 0 && f.io.levels["a"]?[mute] == 0)
    }
    test("P-05 no crash protection by default") { f in
        let m = try f.launch()
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.defaults.object(forKey: "privacyEnabled") == nil)
        try check(try f.engine().pendingUIDs == ["a"])
    }
    test("P-07 offline record while disabled") { f in
        _ = try f.engine().reconcile(one, selectedUIDs: ["a"], target: .muted)
        f.defaults.set(true, forKey: "disabled")
        f.io.inputs = empty
        let m = try f.launch()
        try check(!m.recovering && !m.enabled && m.snapshot.pendingRestores == 1)
        f.io.levels["a"]?[mute] = 0
        f.flush(one)
        try check(f.io.levels["a"]?[mute] == 1 && m.snapshot.waiting == ["a"])
        m.restoreWaiting("a")
        f.flush()
        try check(f.io.levels["a"]?[mute] == 0 && m.snapshot.pendingRestores == 0)
    }
    test("P-08 Push to Mute release without last mic") { f in
        f.defaults.set(Mode.pushToMute.rawValue, forKey: "mode")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live)
        f.keys.send(.down)
        f.flush()
        try check(m.snapshot.audio == .muted && f.io.levels["a"]?[mute] == 1)
        f.flush(empty)
        f.keys.send(.up)
        f.flush()
        try check(m.machine.intent == .muted && m.snapshot.audio == .noDevice)
        f.io.writes = []
        f.flush(one)
        try check(m.snapshot.audio == .muted && f.io.writes == [.init("a", mute, 1)])
    }
    test("P-09 Blocked termination and shortcut disable") { f in
        f.defaults.set(true, forKey: "blocked")
        let m = try f.launch()
        try check(m.machine.intent == .blocked && f.io.levels["a"] == [gain: 0, mute: 1])
        m.send(.disable)
        try check(m.machine.intent == .blocked && m.canToggle(m.snapshot.microphones[0]))
        m.terminationReason = .restart
        m.stop()
        try check(f.defaults.bool(forKey: "blocked") && f.io.levels["a"] == [gain: 0, mute: 1])
        let next = try f.launch()
        try check(next.machine.intent == .blocked && !next.recovering)
        next.disableAndRestore()
        f.flush()
        try check(!next.enabled && f.defaults.bool(forKey: "blocked") && f.io.levels["a"] == [gain: 0.75, mute: 0])
        next.send(.enable)
        f.flush()
        try check(next.machine.intent == .blocked && f.io.levels["a"] == [gain: 0, mute: 1])
        next.terminationReason = .userQuit
        next.stop()
        try check(f.defaults.bool(forKey: "blocked") && f.io.levels["a"] == [gain: 0.75, mute: 0])
    }
    test("L01 interruption cancels press and stale key-up") { f in
        let m = try f.launch()
        for reason in ["sleep", "wake", "lock", "session inactive", "lost tap"] {
            f.keys.sessionIssue = nil
            f.keys.send(.down)
            f.flush()
            try check(m.snapshot.audio == .live)
            f.keys.interrupt(reason)
            f.keys.send(.up)
            f.flush()
            try check(m.snapshot.audio == .muted && m.machine.deadline == nil)
            m.send(.open)
            try check(m.machine.target == .muted && m.shortcutIssue == reason)
        }
    }
    test("L02 serial commands and no writes after stop") { f in
        let m = try f.launch()
        m.send(.open)
        m.send(.mute)
        m.send(.open)
        f.flush()
        try check(f.io.writes.map(\.value) == [1, 0, 1, 0])
        m.stop()
        let writes = f.io.writes
        f.audio.set(.muted)
        f.audio.setControlled("b", true)
        f.flush(both)
        try check(writes == f.io.writes)
    }
    test("L03 exclusive writer") { f in
        let path = f.folder.appendingPathComponent("session.lock").path
        let fd = open(path, O_CREAT | O_RDWR, 0o600)
        let other = open(path, O_RDWR)
        defer { close(fd); close(other) }
        try check(flock(fd, LOCK_EX | LOCK_NB) == 0)
        try check(flock(other, LOCK_EX | LOCK_NB) == -1 && errno == EWOULDBLOCK)
    }
    test("L04 Disable and Enable") { f in
        let m = try f.launch()
        m.disableAndRestore()
        f.flush()
        try check(!m.enabled && f.io.levels["a"]?[mute] == 0 && !f.keys.listening)
        m.send(.enable)
        f.flush()
        try check(m.enabled && m.snapshot.audio == .muted && f.keys.listening)
    }
}
