import Foundation
@testable import HoldMicCore
import HoldMicMac

private func inputChannels(_ count: UInt32, object: UInt32 = 1) -> Inventory {
    Inventory(devices: [mic(object: object, channels: count)])
}

private func isError(_ state: AudioState) -> Bool {
    if case .error = state { return true }
    return false
}

private func canOpen(_ write: FakeControlIO.Write) -> Bool {
    write.control.kind == .mute ? write.value == 0 : write.value > 0
}

@MainActor
func channelChangeBehavior() {
    mainControlChanges()
    incompatibleChannelChanges()
    channelChangeFailures()
    channelChangeRecovery()
}

@MainActor
private func mainControlChanges() {
    test("Privacy reasserts dual mute across 1 → 3 → 1 channels and restores the original gain") { f in
        let original: [Control: Float] = [mute: 0, gain: 0.31]
        f.io.levels["a"] = original
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        try check(m.menuPrivacyStatus == .protected)
        let token = m.snapshot.connections["a"]
        let saved = try RecoveryLog(url: f.file).entries["a"]
        f.io.levels["a"] = [mute: 0, gain: 0]
        f.io.writes = []
        f.flush(inputChannels(3))
        let changed = try RecoveryLog(url: f.file)
        try check(m.menuPrivacyStatus == .protected && m.snapshot.dualMutedUIDs == ["a"])
        try check(f.io.levels["a"] == [mute: 1, gain: 0] && !f.io.writes.contains(where: canOpen))
        try check(changed.entries["a"] == saved && changed.journal.devices["a"]?.channels == 3)
        try check(changed.journal.devices["a"]?.verifiedMuted == true)
        try check(token != nil && m.snapshot.connections["a"] != nil && m.snapshot.connections["a"] != token)
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.io.levels["a"] == original)
        f.io.writes = []
        f.flush(one)
        try check(m.snapshot.audio == .muted && !f.io.writes.contains(where: canOpen))
        try check(f.io.levels["a"] == [mute: 1, gain: 0])
        m.disableAndRestore()
        f.flush()
        try check(f.io.levels["a"] == original && m.snapshot.waiting.isEmpty)
        try check(try RecoveryLog(url: f.file).entries.isEmpty)
    }

    let counts: [UInt32] = [1, 2, 3, 4, 6, 8, 16, 32]
    let profiles: [(String, [Control: Float])] = [
        ("mute", [mute: 0]), ("gain", [gain: 0.625]), ("dual", [mute: 0, gain: 0.625])
    ]
    for from in counts {
        for to in counts where from != to {
            for (profile, original) in profiles {
                test("Main controls \(profile) \(from)->\(to)") { f in
                    let log = try RecoveryLog(url: f.file)
                    let engine = Silencer(io: f.io, log: log)
                    let next = inputChannels(to)
                    f.io.levels["a"] = original
                    func apply(_ inputs: Inventory, _ target: Target, _ time: TimeInterval) -> AudioState {
                        engine.reconcile(inputs, selectedUIDs: ["a"], target: target,
                                         dualMuteUIDs: ["a"], now: time)
                    }
                    try check(apply(inputChannels(from), .muted, 1) == .muted)
                    let records = log.entries["a"]
                    f.io.levels["a"] = original
                    f.io.writes = []
                    try check(apply(next, .muted, 2) == .muted)
                    try check(f.io.writes.count == original.count && !f.io.writes.contains(where: canOpen))
                    for key in original.keys {
                        try check(f.io.levels["a"]?[key] == (key.kind == .mute ? 1 : 0))
                    }
                    try check(log.entries["a"] == records && log.journal.devices["a"]?.channels == to)
                    try check(engine.dualMutedUIDs.contains("a") == (profile == "dual"))
                    f.io.writes = []
                    try check(apply(next, .muted, 3) == .muted && f.io.writes.isEmpty)
                    try check(apply(next, .live, 4) == .live && f.io.levels["a"] == original)
                    try check(apply(next, .blocked, 5) == .muted)
                    let fresh = try f.engine()
                    for time in [6.0, 7.0] {
                        try check(fresh.reconcile(next, selectedUIDs: [], target: .restore, now: time) == .disabled)
                    }
                    try check(f.io.levels["a"] == original && fresh.pendingUIDs.isEmpty)
                }
            }
        }
    }
}

@MainActor
private func incompatibleChannelChanges() {
    test("An input with no channels cannot replace a verified layout") { f in
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        let saved = try Data(contentsOf: f.file)
        f.io.writes = []
        try check(isError(engine.reconcile(inputChannels(0), selectedUIDs: ["a"], target: .muted)))
        try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == saved)
    }

    for count: UInt32 in [1, 3, 8] {
        test("Channel change: do not remap per-channel originals 2->\(count)") { f in
            let left = Control(.volume, 1), right = Control(.volume, 2)
            f.io.levels["a"] = [left: 0.2, right: 0.95]
            let engine = try f.engine()
            let stereo = inputChannels(2)
            try check(engine.reconcile(stereo, selectedUIDs: ["a"], target: .muted) == .muted)
            let saved = try Data(contentsOf: f.file)
            f.io.writes = []
            f.io.levels["a"] = [mute: 0, gain: 0.7]
            for target in [Target.muted, .blocked, .live, .restore] {
                try check(isError(engine.reconcile(inputChannels(count), selectedUIDs: ["a"], target: target)))
            }
            try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == saved)
            f.io.levels["a"] = [left: 0, right: 0]
            try check(engine.reconcile(stereo, selectedUIDs: [], target: .restore) == .disabled)
            try check(f.io.levels["a"] == [left: 0.2, right: 0.95])
        }
    }
    for event in ["new object", "disconnect", "restart", "Core Audio restart"] {
        test("Channel change: ambiguous reconnect after \(event) stays blocked on repeated scans") { f in
            var engine = try f.engine()
            try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
            let saved = try Data(contentsOf: f.file)
            if event == "disconnect" {
                try check(engine.reconcile(empty, selectedUIDs: ["a"], target: .muted) == .noDevice)
            }
            if event == "restart" { engine = try f.engine() }
            if event == "Core Audio restart" { engine.invalidateConnections() }
            let changed = inputChannels(3, object: event == "new object" ? 9 : 1)
            f.io.levels["a"] = [mute: 0, gain: 0.4]
            f.io.writes = []
            for target in [Target.muted, .muted, .blocked, .live, .restore] {
                try check(isError(engine.reconcile(changed, selectedUIDs: ["a"], target: target)))
            }
            try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == saved)
        }
    }

    test("Unmute and restore cannot adopt a new channel count") { f in
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        let saved = try Data(contentsOf: f.file)
        f.io.writes = []
        for target in [Target.live, .restore] {
            try check(isError(engine.reconcile(inputChannels(3), selectedUIDs: ["a"], target: target)))
        }
        try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == saved)
    }

    test("An unsuccessful initial mute cannot authorize a new layout") { f in
        let engine = try f.engine()
        f.io.rejected = [mute, gain]
        try check(isError(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked)))
        f.io.rejected = []
        f.io.writes = []
        try check(isError(engine.reconcile(inputChannels(3), selectedUIDs: ["a"], target: .blocked)))
        try check(f.io.writes.isEmpty)
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        try check(engine.reconcile(inputChannels(3), selectedUIDs: ["a"], target: .blocked) == .muted)
    }

    for event in ["missing", "read failure", "read only", "extra control", "per-channel replacement"] {
        test("Channel change: \(event) on a changed input, then stable controls") { f in
            let engine = try f.engine()
            try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
            let saved = try Data(contentsOf: f.file)
            f.io.writes = []
            switch event {
            case "missing": f.io.levels["a"] = [mute: 0]
            case "read failure": f.io.unreadable = [gain]
            case "read only": f.io.readOnly = [gain]
            case "extra control": f.io.levels["a"]?[Control(.volume, 1)] = 0.5
            default: f.io.levels["a"] = [Control(.mute, 1): 0, Control(.mute, 2): 0]
            }
            let next = inputChannels(2)
            try check(isError(engine.reconcile(next, selectedUIDs: ["a"], target: .blocked)))
            try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == saved)
            f.io.unreadable = []
            f.io.readOnly = []
            f.io.levels["a"] = [mute: 0, gain: 0.7]
            try check(engine.reconcile(next, selectedUIDs: ["a"], target: .blocked) == .muted)
            try check(f.io.levels["a"] == [mute: 1, gain: 0])
        }
    }
}

@MainActor
private func channelChangeFailures() {
    test("A fallback uses the gain observed after the failed mute") { f in
        let engine = try f.engine()
        let next = inputChannels(3)
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted, now: 0) == .muted)
        f.io.levels["a"] = [mute: 0, gain: 0]
        f.io.ignored = [mute]
        try check(isError(engine.reconcile(next, selectedUIDs: ["a"], target: .muted, now: 1)))
        try check(engine.awaitingReadback)
        f.io.ignored = []
        f.io.rejected = [mute]
        f.io.beforeWrite = { [weak io = f.io] in
            io?.beforeWrite = nil
            io?.levels["a"]?[gain] = 0.9
        }
        try check(engine.reconcile(next, selectedUIDs: ["a"], target: .muted, now: 2) == .muted)
        try check(f.io.writes.last == .init("a", gain, 0) && f.io.levels["a"]?[gain] == 0)
        try check(try RecoveryLog(url: f.file).entries["a"]?.first { $0.control == gain }?.value == 0.75)
    }

    for rejected in [false, true] {
        test("A control disappearing during a layout change prevents confirmation or fallback, rejected=\(rejected)") { f in
            let engine = try f.engine()
            try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
            f.io.writes = []
            f.io.levels["a"] = [mute: 0, gain: 0.6]
            if rejected { f.io.rejected = [mute] }
            f.io.beforeWrite = { [weak io = f.io] in io?.levels["a"]?[gain] = nil }
            let next = inputChannels(3)
            let state = engine.reconcile(next, selectedUIDs: ["a"], target: .muted)
            try check(isError(state) && f.io.writes == [.init("a", mute, 1)])
            let saved = try RecoveryLog(url: f.file).journal.devices["a"]
            try check(saved?.channels == 1 && saved?.verifiedMuted == false)
            try check(saved?.originals.first { $0.control == gain }?.value == 0.75)
        }
    }

    for event in ["ignored", "rejected", "control lost during readback"] {
        test("Channel change: \(event) does not confirm privacy or advance the layout") { f in
            f.defaults.set(true, forKey: "privacyEnabled")
            let m = try f.launch()
            f.io.writes = []
            f.io.levels["a"] = [mute: 0, gain: 0.65]
            if event == "ignored" { f.io.ignored = [gain] }
            if event == "rejected" { f.io.rejected = [gain] }
            if event == "control lost during readback" {
                f.io.beforeWrite = { [weak io = f.io] in io?.unreadable = [gain] }
            }
            let next = inputChannels(6)
            f.flush(next)
            try check(f.io.writes.contains(.init("a", mute, 1)))
            try check(isError(m.snapshot.audio) && m.menuPrivacyStatus == .on)
            try check(m.snapshot.connections["a"] == nil)
            let saved = try RecoveryLog(url: f.file).journal.devices["a"]
            try check(saved?.channels == 1 && saved?.verifiedMuted == false)
            m.send(.open)
            f.flush()
            try check(!f.io.writes.contains(where: canOpen))
            f.io.ignored = []
            f.io.rejected = []
            f.io.unreadable = []
            f.io.beforeWrite = nil
            f.flush(next)
            try check(m.snapshot.audio == .muted && m.menuPrivacyStatus == .protected)
            try check(try RecoveryLog(url: f.file).journal.devices["a"]?.channels == 6)
        }
    }
}

@MainActor
private func channelChangeRecovery() {
    test("Channel change: stale open request cannot cross a channel change") { f in
        let m = try f.launch()
        let old = m.snapshot.connections
        f.io.writes = []
        f.io.levels["a"] = [mute: 0, gain: 0.9]
        f.flush(inputChannels(4))
        try check(m.snapshot.audio == .muted && m.snapshot.connections["a"] != nil)
        f.audio.set(.live, connections: old)
        f.flush()
        try check(m.snapshot.audio == .muted && !f.io.writes.contains(where: canOpen))
    }

    test("Channel change: pending restore stays muted, never auto-opens under Privacy") { f in
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        f.flush(empty)
        m.disableAndRestore()
        f.flush(one)
        m.send(.enable)
        f.flush()
        try check(m.snapshot.waiting == ["a"])
        f.io.levels["a"] = [mute: 0, gain: 0]
        f.io.writes = []
        f.flush(inputChannels(3))
        m.send(.open)
        f.flush()
        try check(m.snapshot.waiting == ["a"] && m.snapshot.connections.isEmpty)
        try check(m.snapshot.deviceStates["a"] == .muted && m.menuPrivacyStatus == .on)
        try check(f.io.levels["a"] == [mute: 1, gain: 0] && !f.io.writes.contains(where: canOpen))
        m.disableAndRestore()
        f.flush()
        try check(m.snapshot.waiting.isEmpty && f.io.levels["a"] == [mute: 0, gain: 0.75])
    }

    test("Channel change: saved originals survive repeated changes and Block upgrades") { f in
        let log = try RecoveryLog(url: f.file)
        let engine = Silencer(io: f.io, log: log)
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        var checkpoint = false
        f.io.beforeWrite = { [file = f.file] in
            let stored = try RecoveryLog(url: file).journal.devices["a"]
            if stored?.channels == 1 && stored?.originals.contains(
                .init(control: gain, value: 0.75, used: true)) == true { checkpoint = true }
        }
        f.io.writes = []
        let sequence: [UInt32] = [3, 1, 3, 2, 64, 8, 1, 7]
        for count in sequence {
            f.io.levels["a"] = [mute: 0, gain: 0.1]
            try check(engine.reconcile(inputChannels(count), selectedUIDs: ["a"], target: .blocked) == .muted)
            try check(log.journal.devices["a"]?.channels == count && f.io.levels["a"] == [mute: 1, gain: 0])
        }
        try check(checkpoint && !f.io.writes.contains(where: canOpen))
        f.io.beforeWrite = nil
        try check(engine.reconcile(inputChannels(7), selectedUIDs: [], target: .restore) == .disabled)
        try check(f.io.levels["a"] == [mute: 0, gain: 0.75])
    }

    test("Watchdog uses the verified channel count after a restart and only silences selected devices") { f in
        let log = try RecoveryLog(url: f.file)
        try log.update {
            $0.selectedUIDs = ["a"]
            $0.dualMuteUIDs = ["a"]
            $0.enabled = true
            $0.privacyEnabled = true
            $0.lifecycle = .active
        }
        let engine = Silencer(io: f.io, log: log)
        let next = Inventory(devices: [mic(channels: 8), b])
        for inputs in [one, next] {
            try check(engine.reconcile(inputs, selectedUIDs: ["a"], target: .blocked) == .muted)
        }
        let reopened = try RecoveryLog(url: f.file)
        f.io.writes = []
        f.io.levels["a"] = [mute: 0, gain: 0.35]
        try WatchdogService.emergencyMute(reopened, io: f.io, inventory: { next },
            deadline: f.clock.now + 1, clock: f.clock.read, wait: f.clock.advance)
        try check(f.io.writes == [.init("a", mute, 1), .init("a", gain, 0)])
        try check(reopened.journal.devices["a"]?.verifiedMuted == true)
        try check(reopened.entries["a"]?.contains(.init(control: gain, value: 0.75, used: true)) == true)
    }

    test("Channel change: journal replacement during transition stops every write") { f in
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        let corrupted = Data("corrupt".utf8)
        try corrupted.write(to: f.file)
        f.io.writes = []
        try check(isError(engine.reconcile(inputChannels(3), selectedUIDs: ["a"], target: .blocked)))
        try check(f.io.writes.isEmpty && (try Data(contentsOf: f.file)) == corrupted)
    }
    for stage in ["prepare", "confirm"] {
        test("Channel change: failed \(stage) keeps last accepted count and originals on disk") { f in
            let log = try RecoveryLog(url: f.file)
            let engine = Silencer(io: f.io, log: log)
            try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
            f.io.writes = []
            f.io.levels["a"] = [mute: 0, gain: 0.1]
            var interrupted = false
            let interrupt = { () throws -> Void in
                interrupted = true
                throw Failure("simulated storage failure")
            }
            if stage == "prepare" { log.beforeRename = interrupt }
            else { f.io.beforeWrite = { log.beforeRename = interrupt } }
            try check(isError(engine.reconcile(inputChannels(5), selectedUIDs: ["a"], target: .blocked)))
            try check(interrupted && f.io.writes.isEmpty == (stage == "prepare"))
            try check(!f.io.writes.contains(where: canOpen) && engine.dualMutedUIDs.isEmpty)
            let saved = try RecoveryLog(url: f.file).journal.devices["a"]
            try check(saved?.channels == 1 && saved?.verifiedMuted != true)
            try check(saved?.originals.first { $0.control == gain }?.value == 0.75)
            f.io.beforeWrite = nil
            log.beforeRename = nil
            try check(engine.reconcile(inputChannels(5), selectedUIDs: ["a"], target: .blocked) == .muted)
            try check(log.journal.devices["a"]?.channels == 5)
        }
    }

    test("Channel change: watchdog sees a crash before the new layout was confirmed") { f in
        let log = try RecoveryLog(url: f.file)
        try log.update {
            $0.selectedUIDs = ["a"]
            $0.dualMuteUIDs = ["a"]
            $0.privacyEnabled = true
            $0.enabled = true
            $0.lifecycle = .active
        }
        let engine = Silencer(io: f.io, log: log)
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        try log.recordReadback(engine.deviceStates)
        f.io.levels["a"] = [mute: 0, gain: 0.6]
        f.io.ignored = [mute, gain]
        try check(isError(engine.reconcile(inputChannels(3), selectedUIDs: ["a"], target: .blocked)))
        f.io.ignored = []
        f.io.writes = []
        let recovered = try RecoveryLog(url: f.file)
        try WatchdogService.emergencyMute(recovered, io: f.io, inventory: { inputChannels(3) },
            deadline: f.clock.now + 1, clock: f.clock.read, wait: f.clock.advance)
        try check(f.io.writes.isEmpty && recovered.journal.devices["a"]?.verifiedMuted == false)
        try check(recovered.journal.devices["a"]?.channels == 1)
        try check(recovered.entries["a"]?.first { $0.control == gain }?.value == 0.75)
    }

    test("Channel change: one incompatible mic cannot block mute on another changed mic") { f in
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        f.io.levels["b"] = [Control(.volume, 1): 0.6]
        f.flush(both)
        f.io.writes = []
        f.io.levels["a"] = [mute: 0, gain: 0.5]
        f.io.levels["b"] = [Control(.volume, 1): 0.7, Control(.volume, 2): 0.8]
        f.flush(Inventory(devices: [mic("b", object: 2, channels: 2), mic(channels: 6)]))
        try check(isError(m.snapshot.audio) && m.snapshot.deviceStates["a"] == .muted)
        try check(f.io.writes == [.init("a", mute, 1)])
        try check(m.snapshot.connections["a"] != nil && m.snapshot.connections["b"] == nil)
    }

    test("Missing gain on a fixed channel count still permits mute and prevents restore") { f in
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        f.io.levels["a"] = [mute: 0]
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        try check(engine.dualMutedUIDs.isEmpty && f.io.levels["a"]?[mute] == 1)
        f.io.writes = []
        try check(isError(engine.reconcile(one, selectedUIDs: [], target: .restore)))
        try check(engine.pendingUIDs == ["a"] && f.io.writes.isEmpty)
        f.io.levels["a"]?[gain] = 0
        try check(engine.reconcile(one, selectedUIDs: [], target: .restore) == .disabled)
        try check(f.io.levels["a"] == [mute: 0, gain: 0.75])
    }

    test("Channel change: native mute rejected, valid main gain fallback restores exactly") { f in
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        f.io.rejected = [mute]
        f.io.levels["a"] = [mute: 0, gain: 0.5]
        let changed = inputChannels(7)
        try check(engine.reconcile(changed, selectedUIDs: ["a"], target: .muted) == .muted)
        try check(f.io.levels["a"] == [mute: 0, gain: 0] && engine.dualMutedUIDs.isEmpty)
        f.io.rejected = []
        try check(engine.reconcile(changed, selectedUIDs: [], target: .restore) == .disabled)
        try check(f.io.levels["a"] == [mute: 0, gain: 0.75])
    }

    test("Channel change: original zero gain and original mute stay intact") { f in
        let original: [Control: Float] = [mute: 1, gain: 0]
        f.io.levels["a"] = original
        let engine = try f.engine()
        try check(engine.reconcile(one, selectedUIDs: ["a"], target: .blocked) == .muted)
        f.io.levels["a"] = [mute: 0, gain: 0.8]
        let next = inputChannels(3)
        try check(engine.reconcile(next, selectedUIDs: ["a"], target: .blocked) == .muted)
        try check(engine.reconcile(next, selectedUIDs: [], target: .restore) == .disabled)
        try check(f.io.levels["a"] == original && !f.io.writes.contains(where: canOpen))
    }

    test("Channel change: group only admits a reconfigured mic after verified dual mute") { f in
        f.io.inputs = both
        f.defaults.set(true, forKey: "privacyEnabled")
        let m = try f.launch()
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live)
        let changed = Inventory(devices: [a, mic("b", object: 2, channels: 3)])
        try f.io.checkVerifiedJoin("b", dual: true) { f.flush(changed) }
        try check(m.snapshot.audio == .live && f.io.levels["b"] == [mute: 0, gain: 0.5])
    }
}
