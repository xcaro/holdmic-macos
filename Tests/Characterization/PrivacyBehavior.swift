import Foundation
@testable import HoldMicCore
@testable import HoldMicMac

@MainActor
func privacyBehavior() {
    test("D7 each successful watchdog arm resets the retry budget") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        for count in 2...6 {
            f.helper.running = false
            f.flush()
            try check(m.watchdogStatus == .retrying && m.menuPrivacyStatus == .on)
            f.clock.advance(0.5)
            f.flush()
            try check(f.helper.launches.count == count && m.watchdogStatus == .armed)
            try check(m.menuPrivacyStatus == .protected)
        }
    }
    test("D6 Disabled still mutes a waiting input and only eligible inputs arm the helper") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        f.flush(empty)
        m.disableAndRestore()
        f.flush()
        f.io.levels["a"] = [mute: 0, gain: 0.75]
        f.io.writes = []
        f.flush(one)
        try check(!m.enabled && !f.helper.running && m.snapshot.waiting == ["a"])
        try check(f.io.levels["a"] == [mute: 1, gain: 0])
        m.send(.enable)
        f.flush()
        try check(m.snapshot.connections.isEmpty && !f.helper.running)
        f.flush(both)
        try check(f.helper.running && m.snapshot.waiting == ["a"] && m.menuPrivacyStatus == .on)
        m.send(.open)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .muted, "b": .live])
        try check(!f.io.writes.contains(.init("a", mute, 0)))
    }
    test("D1 only a Privacy transition prompts and freezes the connections already Live") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.open)
        f.flush()
        f.flush(one)
        f.flush(both)
        try check(m.snapshot.audio == .mixed)
        var prompts = [[String]]()
        m.warnLiveOnPrivacy = { inputs in
            prompts.append(inputs.map(\.uid))
            return false
        }
        m.privacyEnabled = true
        m.send(.open) // The main queue has not received the Privacy snapshot yet.
        f.flush()
        try check(prompts == [["a"]] && m.controlAllInputs && m.needsMuteBeforeLive)
        f.io.levels["c"] = [mute: 0, gain: 0.4]
        let three = Inventory(devices: [a, b, mic("c", object: 3)])
        f.flush(three)
        m.send(.down)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted, "c": .muted])
        try check(m.snapshot.dualMutedUIDs == ["b", "c"])
        m.send(.up)
        m.send(.mute)
        f.flush()
        try check(m.snapshot.dualMutedUIDs == ["a", "b", "c"] && !m.needsMuteBeforeLive)
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && prompts == [["a"]])
    }
    test("A8 Disable and Enable require a new helper handshake") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        try check(m.menuPrivacyStatus == .protected)
        m.disableAndRestore()
        f.audio.synchronize()
        f.helper.fail = true
        m.send(.enable)
        f.audio.synchronize()
        f.watchdog.synchronize()
        try check(m.watchdogStatus != .armed && m.menuPrivacyStatus == .on)
        f.flush()
        try check(!f.helper.running && m.watchdogStatus == .retrying && m.menuPrivacyStatus == .on)
    }
    test("A8 Protected cannot survive a failed Privacy restart before main catches up") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        try check(m.menuPrivacyStatus == .protected)
        m.privacyEnabled = false
        f.audio.synchronize()
        f.watchdog.synchronize()
        f.helper.fail = true
        m.privacyEnabled = true
        f.audio.synchronize()
        f.watchdog.synchronize()
        try check(!f.helper.running && m.menuPrivacyStatus == .on && m.watchdogStatus != .armed)
        f.flush()
        try check(m.menuPrivacyStatus == .on && m.watchdogStatus == .retrying)
    }
    test("A8 a queued armed callback cannot protect the next session") { f in
        let m = try f.launch()
        m.privacyEnabled = true
        f.audio.synchronize()
        f.watchdog.synchronize()
        try check(f.helper.running)
        m.privacyEnabled = false
        f.audio.synchronize()
        f.watchdog.synchronize()
        f.helper.fail = true
        m.privacyEnabled = true
        var falselyProtected = false
        m.changed = { [weak m] in
            if m?.menuPrivacyStatus == .protected { falselyProtected = true }
        }
        f.flush()
        try check(!falselyProtected && m.menuPrivacyStatus == .on)
    }
    test("A4 interrupt between gain and native unmute cancels remaining live writes") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        let writing = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        f.io.writes = []
        f.io.beforeWrite = { [weak io = f.io] in
            io?.beforeWrite = nil
            writing.signal()
            if resume.wait(timeout: .now() + 2) != .success { throw Failure("test timeout") }
        }
        m.send(.open)
        let started = writing.wait(timeout: .now() + 2)
        f.keys.interrupt("screen locked")
        resume.signal()
        f.flush()
        try check(started == .success && f.io.writes.first == .init("a", gain, 0.75))
        try check(!f.io.writes.contains(.init("a", mute, 0)))
        try check(m.snapshot.audio == .muted && f.io.levels["a"] == [mute: 1, gain: 0])
    }
    test("W01 opt in and leave Privacy without interrupting an unchanged Live group") { f in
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
        try check(f.helper.running && m.snapshot.audio == .muted && f.io.levels["a"]?[gain] == 0)
        m.send(.block)
        f.flush(empty)
        try check(m.machine.intent == .blocked && f.helper.running)
        f.flush(one)
        var prompted = false
        m.confirmRestoreAutomaticInputs = { _ in prompted = true; return true }
        m.privacyEnabled = false
        f.flush()
        try check(!prompted && m.machine.intent == .blocked && m.privacyEnabled && f.helper.running)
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
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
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
        try check(m.snapshot.audio == .mixed && !f.io.writes.contains(.init("b", mute, 0)))
        m.send(.mute)
        f.flush()
        try check(m.snapshot.dualMutedUIDs == ["a", "b"])
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.io.levels["b"]?[mute] == 0)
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
        try check(m.menuPrivacyStatus == .on)
        f.keys.send(.down)
        f.flush()
        try check(m.snapshot.audio == .live)
        f.keys.send(.interrupted)
        f.flush()
        try check(m.snapshot.audio == .muted && f.io.levels["a"]?[gain] == 0)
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
        try check(f.io.levels["a"]?[mute] == 1 && f.io.levels["a"]?[gain] == 0)
    }
    test("W07 leaving Privacy revokes journal ownership before restoring automatic microphones") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        f.io.inputs = both
        let m = try f.launch()
        m.send(.open)
        f.flush()
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(m.snapshot.selection.uids == ["a", "b"] && m.snapshot.audio == .live)
        var confirmedUIDs = [String]()
        m.confirmRestoreAutomaticInputs = { devices in
            confirmedUIDs = devices.map(\.uid)
            return true
        }
        var state: Journal?
        let file = f.file
        f.io.beforeWrite = {
            let journal = try RecoveryLog(url: file).journal
            if journal.devices["b"]?.disposition == .pendingRestore { state = journal }
        }
        m.privacyEnabled = false
        f.flush()
        try check(confirmedUIDs == ["b"] && !m.privacyEnabled)
        try check(state?.selectedUIDs == ["a"] && state?.devices["b"]?.disposition == .pendingRestore)
        try check(!f.helper.running && f.helper.disarms == 1)
        try check(m.snapshot.audio == .live && f.io.levels["a"]?[mute] == 0)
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
            m.send(.open)
            f.flush()
            try check(!f.helper.running && m.snapshot.waiting == ["a"] && m.snapshot.connections.isEmpty)
            try check(f.io.levels["a"]?[mute] == 1)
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
    test("W13 Privacy protects automatically selected microphones across restart and reconnect") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        f.io.inputs = empty
        let m = try f.launch(selected: [:])
        m.controlAllInputs = false
        m.globalDualMute = false
        f.flush()
        try check(m.controlAllInputs && m.globalDualMute && !m.canToggleAllInputs && !f.helper.running)
        try check(!f.defaults.bool(forKey: "controlAllInputs") && !f.defaults.bool(forKey: "globalDualMute"))

        var beforeMute: Journal?
        let file = f.file
        f.io.beforeWrite = { beforeMute = try RecoveryLog(url: file).journal }
        f.flush(one)
        f.io.beforeWrite = nil
        try check(beforeMute?.selectedUIDs == ["a"] && beforeMute?.dualMuteUIDs == ["a"])
        try check(beforeMute?.privacyEnabled == true && f.io.levels["a"]?[gain] == 0)
        try check(m.watchdogStatus == .armed && m.snapshot.audio == .muted)
        try check(m.snapshot.microphones.count == 1)
        try check(m.snapshot.microphones.allSatisfy { $0.selected && !m.canToggle($0) })

        f.flush(empty)
        try check(try RecoveryLog(url: file).journal.selectedUIDs == ["a"])
        let restarted = try f.launch(selected: nil)
        try check(restarted.controlAllInputs && restarted.recoveredPrivately && restarted.watchdogStatus == .armed)
        try check(try RecoveryLog(url: file).journal.selectedUIDs == ["a"])
        f.flush(both)
        restarted.send(.open)
        f.flush()
        try check(restarted.snapshot.deviceStates == ["a": .live, "b": .live])
        f.flush(one)
        f.io.writes = []
        try f.io.checkVerifiedJoin("b", dual: true) {
            f.flush(Inventory(devices: [a, mic("b", object: 2, primary: true)]))
        }
        try check(restarted.snapshot.deviceStates == ["a": .live, "b": .live])
        try check(f.io.writes.contains(.init("b", mute, 0)))

        try check(f.defaults.dictionary(forKey: "controlledInputs")?.isEmpty == true)
    }
    test("W14 returning to Normal restores saved selection and dual mute preferences") { f in
        f.io.inputs = both
        let m = try f.launch()
        m.setDualMute(m.snapshot.microphones[0], true)
        f.flush()
        m.send(.open)
        f.flush()
        var warnings = [[String]]()
        m.warnLiveOnPrivacy = { devices in
            warnings.append(devices.map(\.uid))
            return false
        }
        m.privacyEnabled = true
        f.flush()
        try check(warnings == [["a"]])
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        try check(m.snapshot.selection.uids == ["a", "b"] && f.io.levels["b"]?[gain] == 0)
        try check(m.controlAllInputs && m.globalDualMute && !m.canToggleAllInputs)
        try check(m.snapshot.dualMuteUIDs == ["a"])
        m.setDualMute(m.snapshot.microphones[0], false)
        f.flush()
        try check(f.defaults.stringArray(forKey: "dualMuteInputs") == ["a"])
        try check(!f.defaults.bool(forKey: "controlAllInputs") && !f.defaults.bool(forKey: "globalDualMute"))
        var prompts = [[String]]()
        m.confirmRestoreAutomaticInputs = { devices in
            prompts.append(devices.map(\.uid))
            return false
        }
        m.privacyEnabled = false
        f.flush()
        try check(prompts == [["b"]] && m.privacyEnabled && m.watchdogStatus == .armed)
        try check(f.io.levels["b"]?[mute] == 1 && f.io.levels["b"]?[gain] == 0)
        m.confirmRestoreAutomaticInputs = { devices in
            prompts.append(devices.map(\.uid))
            return true
        }
        m.privacyEnabled = false
        f.flush()
        try check(prompts == [["b"], ["b"]] && !m.privacyEnabled && m.watchdogStatus == .off)
        try check(!m.controlAllInputs && !m.globalDualMute && m.canToggleAllInputs)
        try check(m.snapshot.selection.uids == ["a"] && m.snapshot.dualMuteUIDs == ["a"])
        try check(m.snapshot.deviceStates == ["a": .live] && m.snapshot.waiting.isEmpty)
        try check(f.io.levels["b"]?[mute] == 0)
    }
    test("W15 Privacy warning can mute every mic and leaves Normal switches independent") { f in
        f.io.inputs = both
        let m = try f.launch()
        m.controlAllInputs = true
        f.flush()
        m.send(.open)
        f.flush()
        var warnings = [[String]]()
        m.warnLiveOnPrivacy = { devices in
            warnings.append(devices.map(\.uid))
            return true
        }
        m.privacyEnabled = true
        f.flush()
        try check(warnings == [["a", "b"]] && m.privacyEnabled && m.watchdogStatus == .armed)
        f.flush() // Drain the mute requested from the main-thread alert.
        try check(m.machine.target == .muted && m.snapshot.dualMutedUIDs == ["a", "b"])
        m.privacyEnabled = false
        f.flush()
        try check(m.controlAllInputs && !m.globalDualMute && !m.privacyEnabled)
        m.privacyEnabled = true
        f.flush()
        try check(warnings.count == 1 && m.controlAllInputs && m.globalDualMute)
    }
    test("W16 OK keeps the current Live mic until the next mute and open") { f in
        f.io.inputs = both
        let m = try f.launch()
        m.globalDualMute = true
        m.send(.open)
        f.flush()
        f.io.writes = []
        m.privacyEnabled = true
        f.flush()
        try check(!f.io.writes.contains { $0.uid == "a" } && m.snapshot.dualMutedUIDs == ["b"])
        try check(m.needsMuteBeforeLive)
        m.send(.open)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        m.send(.mute)
        f.flush()
        try check(!m.needsMuteBeforeLive && m.snapshot.dualMutedUIDs == ["a", "b"])
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.io.levels["a"]?[gain] == 0.75 && f.io.levels["b"]?[gain] == 0.5)
        m.privacyEnabled = false
        f.flush()
        try check(!m.controlAllInputs && m.globalDualMute && m.snapshot.selection.uids == ["a"])
    }
    test("W17 Privacy checks queued Live requests and preserves an unchanged held group on exit") { f in
        let m = try f.launch()
        m.controlAllInputs = true
        f.flush()
        var warnings = 0
        m.warnLiveOnPrivacy = { _ in warnings += 1; return false }
        f.keys.send(.down)
        m.privacyEnabled = true
        f.flush()
        try check(warnings == 1 && m.snapshot.audio == .live && m.machine.pressedAt != nil)
        m.privacyEnabled = false
        f.flush()
        try check(!m.privacyEnabled && m.snapshot.audio == .live && m.machine.pressedAt != nil)
    }
    test("W18 menu shows Protected only for confirmed mute with crash protection") { f in
        let m = try f.launch()
        try check(m.menuPrivacyStatus == nil)
        m.privacyEnabled = true
        try check(m.menuPrivacyStatus == .on)
        f.flush()
        try check(m.indicator == .standby && m.menuPrivacyStatus == .protected)
        m.send(.open)
        try check(m.indicator == .standby && m.menuPrivacyStatus == .on)
        f.flush()
        try check(m.indicator == .live && m.menuPrivacyStatus == .on)
        try f.io.checkVerifiedJoin("b", dual: true) { f.flush(both) }
        try check(m.snapshot.audio == .live && m.menuPrivacyStatus == .on)
        m.send(.mute)
        f.flush()
        try check(m.menuPrivacyStatus == .protected)
        f.flush(one)
        try check(m.snapshot.audio == .muted && m.menuPrivacyStatus == .on)
        m.send(.block)
        f.flush(both)
        try check(m.indicator == .blocked && m.menuPrivacyStatus == .protected)
        m.send(.unblock)
        m.privacyEnabled = false
        try check(m.menuPrivacyStatus == nil)
    }
}
