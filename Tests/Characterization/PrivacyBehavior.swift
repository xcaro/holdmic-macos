import Foundation
@testable import HoldMicCore
@testable import HoldMicMac

func privacyBehavior() {
    test("W01 opt in, keep Live, disable independently") { f in
        let m = try f.launch()
        try check(!m.privacyEnabled && !f.helper.running && f.helper.launches.isEmpty)
        m.send(.open)
        f.flush()
        let writes = f.io.writes
        m.privacyEnabled = true
        f.flush()
        let journal = try RecoveryLog(url: f.file).journal
        try check(m.watchdogStatus == .armed && f.helper.launches == [journal.sessionID])
        try check(journal.privacyEnabled && m.snapshot.audio == .live && f.defaults.bool(forKey: "privacyEnabled"))
        m.privacyEnabled = false
        f.flush()
        try check(!f.helper.running && f.helper.disarms == 1 && m.watchdogStatus == .off)
        try check(m.snapshot.audio == .live && f.io.writes == writes)
    }
    test("W02 Disabled, empty selection, Blocked and disconnected") { f in
        f.defaults.set(true, forKey: "disabled")
        let m = try f.launch(selected: [:])
        m.privacyEnabled = true
        f.flush()
        try check(f.helper.launches.isEmpty && f.defaults.bool(forKey: "privacyEnabled"))
        m.send(.enable)
        f.flush()
        try check(f.helper.launches.isEmpty)
        m.setControlled(m.snapshot.microphones[0], true)
        f.flush()
        try check(f.helper.running && m.snapshot.audio == .muted)
        m.send(.block)
        f.flush(empty)
        try check(m.machine.intent == .blocked && f.helper.running)
        f.flush(one)
        m.privacyEnabled = false
        f.flush()
        try check(m.machine.intent == .blocked && !f.helper.running && f.helper.launches.count == 1)
        try check(try RecoveryLog(url: f.file).entries["a"]?.contains { $0.control == gain && $0.value == 0.75 } == true)
        try check(f.io.levels["a"] == [gain: 0, mute: 1])
    }
    test("W03 Privacy cancels pending and newly created reconnect windows") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.open)
        f.flush()
        let primary = Inventory(devices: [a, mic("b", object: 2, primary: true)])
        f.flush(one)
        f.flush(both)
        m.privacyEnabled = true
        f.flush()
        m.privacyEnabled = false
        f.flush(primary)
        try check(m.snapshot.audio == .mixed && f.io.levels["b"]?[mute] == 1)
        m.privacyEnabled = true
        f.flush(one)
        f.io.writes = []
        f.flush(primary)
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        try check(!f.io.writes.contains(.init("b", mute, 0)))
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.io.writes.last == .init("b", mute, 0))
        m.send(.interrupted)
        f.flush()
        try check(m.snapshot.audio == .muted)
    }
    for reason in [TerminationReason.logout, .shutdown, .restart, .userQuit, .userDisable] {
        for blocked in [false, true] {
            test("W04 Privacy \(reason) blocked=\(blocked)") { f in
                f.defaults.set(true, forKey: "privacyEnabled")
                f.defaults.set(blocked, forKey: "blocked")
                let m = try f.launch()
                if !blocked { m.send(.open); f.flush() }
                var intent: Lifecycle?
                let file = f.file
                f.helper.onDisarm = { intent = try? RecoveryLog(url: file).journal.lifecycle }
                if reason == .userDisable {
                    m.disableAndRestore()
                    f.flush()
                    try check(!m.enabled && m.watchdogStatus == .off)
                } else {
                    m.terminationReason = reason
                    m.stop()
                }
                try check(intent == (reason.explicitRestore ? .restoring : .preservingMute))
                try check(!f.helper.running && f.helper.disarms == 1)
                try check(f.io.levels["a"]?[mute] == (reason.explicitRestore ? 0 : 1))
                let log = try RecoveryLog(url: f.file)
                try check(log.journal.blocked == blocked && log.journal.privacyEnabled)
                try check(log.journal.terminationReason == reason)
                try check(log.entries.isEmpty == reason.explicitRestore)
            }
        }
    }
    test("W05 degraded controls, exact bounded backoff and manual retry") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        f.helper.running = false
        f.helper.fail = true
        f.flush()
        try check(m.watchdogStatus == .retrying && m.snapshot.audio == .live)
        for (index, delay) in [0.5, 2.0, 5.0].enumerated() {
            let deadline = f.clock.now + delay
            f.clock.now = deadline - 0.001
            f.flush()
            try check(f.helper.launches.count == index + 1)
            f.clock.now = deadline
            f.flush()
            try check(f.helper.launches.count == index + 2 && m.snapshot.audio == .live)
        }
        f.clock.advance(60)
        f.flush()
        try check(m.watchdogStatus == .unavailable && m.watchdogStatus.warning != nil && f.helper.launches.count == 4)
        m.send(.mute)
        f.flush()
        f.keys.send(.down)
        f.flush()
        try check(m.snapshot.audio == .live)
        f.keys.send(.interrupted)
        f.flush()
        try check(m.snapshot.audio == .muted)
        m.send(.open)
        f.flush()
        let writes = f.io.writes
        f.helper.fail = false
        m.retryWatchdog()
        f.flush()
        try check(f.helper.running && f.helper.launches.count == 5 && m.watchdogStatus == .armed)
        try check(m.snapshot.audio == .live && f.io.writes == writes)
    }
    test("W06 Privacy recovery mutes before control without Default dialog") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        let session = try RecoveryLog(url: f.file).journal.sessionID
        let restarted = try f.launch()
        try check(restarted.privacyEnabled && restarted.recoveredPrivately && !restarted.recovering)
        try check(restarted.snapshot.audio == .muted && f.helper.launches.last != session)
        try check(f.io.levels["a"]?[mute] == 1)
    }
    test("W07 deselect revokes journal ownership before restore, protects surviving Live input") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.open)
        f.flush()
        var state: Journal?
        let file = f.file
        f.io.beforeWrite = { state = try RecoveryLog(url: file).journal }
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(state?.selectedUIDs == ["a"] && state?.devices["b"]?.disposition == .pendingRestore)
        try check(f.helper.running && f.helper.disarms == 0 && f.helper.launches.count == 1)
        try check(m.snapshot.audio == .live && f.io.levels["a"]?[mute] == 0)
        m.setControlled(m.snapshot.microphones[0], false)
        f.flush()
        try check(f.helper.disarms == 1 && !f.helper.running)
    }
    test("W08 bounded emergency retry isolates device failures") { f in
        let log = try RecoveryLog(url: f.file)
        try log.update {
            $0.lifecycle = .active
            $0.selectedUIDs = ["a", "b", "absent"]
            $0.privacyEnabled = true
            $0.enabled = true
        }
        f.io.levels["a"] = [:]
        var calls = 0
        try WatchdogService.emergencyMute(log, io: f.io, inventory: { calls += 1; return both },
                                          deadline: 12, clock: f.clock.read, wait: f.clock.advance)
        try check((25...26).contains(calls) && f.clock.now == 12)
        try check(f.io.writes == [.init("b", mute, 1)] && log.journal.devices["b"]?.verifiedMuted == true)
        try check(log.journal.lifecycle == .recovering && log.journal.devices["absent"] == nil)
    }
    test("W09 pending restore stays muted across Privacy changes") { f in
        let m = try f.launch()
        f.flush(empty)
        m.setControlled(m.snapshot.microphones[0], false)
        f.flush(one)
        for value in [true, false] {
            m.privacyEnabled = value
            f.flush()
            try check(!f.helper.running && m.snapshot.waiting == ["a"] && f.io.levels["a"]?[mute] == 1)
        }
    }
    test("W10 interrupt during a queued open cancels the HAL write") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        f.io.writes = []
        f.io.beforeRead = { [weak audio = f.audio] _, _ in audio?.interruptPendingOpens() }
        m.send(.open)
        f.flush()
        m.send(.interrupted)
        f.flush()
        try check(!f.io.writes.contains(.init("a", mute, 0)) && m.snapshot.audio == .muted)
    }
    test("W11 slow HAL read crosses reconnect cutoff before open") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.open)
        f.flush()
        f.flush(one)
        f.flush(both)
        f.clock.advance(2.9)
        var reads = 0
        f.io.beforeRead = { [clock = f.clock] uid, key in
            guard uid == "b", key == mute else { return }
            reads += 1
            if reads == 3 { clock.advance(0.2) }
        }
        f.io.writes = []
        f.flush(Inventory(devices: [a, mic("b", object: 2, primary: true)]))
        try check(reads >= 3 && m.snapshot.audio == .mixed && !f.io.writes.contains(.init("b", mute, 0)))
    }
    test("W12 stale matching target cannot confirm current open") { f in
        let m = try f.launch()
        m.send(.open)
        try check(m.presentation.hudFeedback?.state == .muted && m.presentation.feedback == nil)
        f.flush()
        try check(m.presentation.feedback?.state == .live)
        m.send(.mute)
        try check(m.presentation.hudFeedback?.state == .live && m.presentation.feedback == nil)
        m.send(.open)
        try check(m.presentation.hudFeedback?.state == .live && m.presentation.feedback == nil)
        f.flush()
        try check(m.presentation.feedback?.state == .live)
    }
}
