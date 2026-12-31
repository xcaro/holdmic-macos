import Foundation
@testable import HoldMicCore

func recoveryBehavior() {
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
