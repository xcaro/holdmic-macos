import Foundation
@testable import HoldMicCore

@MainActor
func recoveryBehavior() {
    test("A2 corruption during the final reconnect scan prevents the opening write") { f in
        f.defaults.set(true, forKey: "controlAllInputs")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        let broken = Data("{broken".utf8)
        var scansAfterMute = 0
        var changed = false
        f.io.writes = []
        f.io.beforeInventory = { [weak io = f.io, file = f.file] in
            guard io?.writes.last == .init("b", mute, 1) else { return }
            scansAfterMute += 1
            if scansAfterMute == 2 { changed = (try? broken.write(to: file)) != nil }
        }
        f.flush(both)
        f.flush()
        try check(changed && f.io.writes == [.init("b", mute, 1)])
        try check(m.indicator == .error && m.snapshot.connections.isEmpty)
        try check(try Data(contentsOf: f.file) == broken)
    }
    test("A9 a failed restore takes priority over Disabled until successful retry") { f in
        let m = try f.launch()
        f.io.rejected = [mute]
        m.disableAndRestore()
        f.flush()
        try check(!m.enabled && m.snapshot.restoreIssues.count == 1 && m.snapshot.waiting == ["a"])
        try check(m.indicator == .error && m.snapshot.audio == .error(m.snapshot.restoreIssues))
        f.io.rejected = []
        m.restoreWaiting("a")
        f.flush()
        try check(m.snapshot.restoreIssues.isEmpty && m.snapshot.waiting.isEmpty)
        try check(m.indicator == .disabled && f.io.levels["a"] == [mute: 0, gain: 0.75])
    }
    test("A3 a late gain read cannot replace a missing baseline, even after restart") { f in
        f.io.unreadable = [gain]
        f.io.beforeWrite = { [weak io = f.io] in io?.levels["a"]?[gain] = 0 }
        let m = try f.launch()
        try check(f.io.levels["a"] == [mute: 1, gain: 0])
        try check(m.snapshot.recoveryWarnings.first?.contains("Original gain unavailable") == true)
        f.io.beforeWrite = nil
        f.io.unreadable = []
        f.flush(one)
        let originals = try RecoveryLog(url: f.file).entries["a"]
        try check(originals == [.init(control: mute, value: 0, used: true)])
        m.stop()
        let next = try f.launch(selected: nil)
        f.io.writes = []
        next.disableAndRestore()
        f.flush()
        try check(f.io.writes == [.init("a", mute, 0)] && next.snapshot.waiting.isEmpty)
        try check(next.snapshot.recoveryWarnings == m.snapshot.recoveryWarnings)
    }
    test("R05 helper writes only mute and zero gain for owned UIDs, never on corrupt data") { f in
        let store = try RecoveryLog(url: f.file)
        try store.update {
            $0.lifecycle = .active
            $0.enabled = true
            $0.blocked = true
            $0.privacyEnabled = true
            $0.selectedUIDs = ["a"]
        }
        func protect() throws {
            try WatchdogService.emergencyMute(store, io: f.io, inventory: { both },
                deadline: f.clock.now + 1, clock: f.clock.read, wait: f.clock.advance)
        }
        try protect()
        try check(f.io.writes == [.init("a", mute, 1), .init("a", gain, 0)])
        try check(store.entries["a"]?.first { $0.control == gain }?.value == 0.75)
        f.io.writes = []
        f.io.levels["a"] = [mute: 0, gain: 0.75]
        let invalid = Data("bad".utf8)
        try invalid.write(to: f.file)
        do {
            try protect()
            throw Failure("corrupt journal accepted")
        } catch JournalError.load {}
        try check(f.io.writes.isEmpty)
        try check(try Data(contentsOf: f.file) == invalid)
    }
    for privacy in [false, true] {
        test("A2 corrupt active journal blocks every write, privacy=\(privacy)") { f in
            f.defaults.set(privacy, forKey: "privacyEnabled")
            f.io.inputs = both
            let m = try f.launch(selected: ["a": "A", "b": "B"])
            f.io.writes = []
            let broken = Data("{broken".utf8)
            try broken.write(to: f.file)
            f.flush(both)
            try check(m.indicator == .error && m.menuPrivacyStatus != .protected)
            guard case .error(let reasons) = m.snapshot.audio else { throw Failure("no warning") }
            try check(reasons.joined().contains("may be open"))
            m.send(.open)
            f.flush()
            f.io.levels["b"] = [mute: 0, gain: 0.65]
            m.send(.block)
            f.flush()
            m.disableAndRestore()
            f.flush()
            m.terminationReason = .userQuit
            m.stop()
            try check(f.io.writes.isEmpty)
            try check(try Data(contentsOf: f.file) == broken)
        }
    }
    test("A2 corruption after reading a control also prevents an open") { f in
        let m = try f.launch()
        f.io.writes = []
        let broken = Data("{broken".utf8)
        var changed = false
        f.io.beforeRead = { [file = f.file] _, _ in
            if !changed { changed = (try? broken.write(to: file)) != nil }
        }
        m.send(.open)
        f.flush()
        try check(changed && f.io.writes.isEmpty && m.indicator == .error)
        try check(try Data(contentsOf: f.file) == broken)
    }
    test("R01 originals durable before HAL, second audit releases") { f in
        let s = try f.engine()
        var observed = false
        f.io.beforeWrite = { [file = f.file] in
            let log = try RecoveryLog(url: file)
            observed = log.entries["a"]?.contains { $0.control == gain && $0.value == 0.75 } == true
        }
        try check(s.reconcile(one, selectedUIDs: ["a"], target: .blocked, now: 1) == .muted)
        try check(observed && s.pendingUIDs == ["a"])
        let restarted = try f.engine()
        try check(restarted.reconcile(one, selectedUIDs: [], target: .restore, now: 2) == .disabled)
        try check(f.io.levels["a"] == [mute: 0, gain: 0.75] && restarted.pendingUIDs == ["a"])
        _ = restarted.reconcile(one, selectedUIDs: [], target: .restore, now: 2.099)
        try check(restarted.pendingUIDs == ["a"])
        _ = restarted.reconcile(one, selectedUIDs: [], target: .restore, now: 2.101)
        try check(restarted.pendingUIDs.isEmpty)
    }
    test("R02 failed restore retains records") { f in
        let s = try f.engine()
        _ = s.reconcile(one, selectedUIDs: ["a"], target: .muted)
        f.io.ignored = [mute]
        guard case .error = s.reconcile(one, selectedUIDs: [], target: .restore) else { throw Failure("restore") }
        try check(try f.engine().pendingUIDs == ["a"])
    }
    test("R03 corrupt record preserved") { f in
        let data = Data("{bad".utf8)
        try data.write(to: f.file)
        try check((try? f.engine()) == nil && f.io.writes.isEmpty)
        try check(try Data(contentsOf: f.file) == data)
    }
    test("R04 persistence failure prevents writes") { f in
        let s = try f.engine()
        try FileManager.default.createDirectory(at: f.file, withIntermediateDirectories: true)
        guard case .error = s.reconcile(one, selectedUIDs: ["a"], target: .muted) else { throw Failure("save") }
        try check(f.io.writes.isEmpty)
    }
}
