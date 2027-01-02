import HoldMicCore

@MainActor
func microphoneBehavior() {
    test("M08 mixed channels cover one layer, a rejected input cannot stop a sibling") { f in
        let left = Control(.mute, 1), right = Control(.volume, 2)
        let original: [Control: Float] = [left: 0, right: 0.6]
        f.io.levels["a"] = original
        f.io.levels["c"] = [mute: 0, gain: 0.9]
        f.io.inputs = Inventory(devices: [mic(channels: 2), b, mic("c", object: 3, primary: true)])
        f.io.rejectedByUID["b"] = [mute, gain]
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.block)
        f.flush()
        try check(m.indicator == .error && m.snapshot.deviceStates["a"] == .muted)
        try check(m.snapshot.dualMutedUIDs.isEmpty && f.io.levels["a"] == [left: 1, right: 0])
        try check(f.io.levels["b"] == [mute: 0, gain: 0.5])
        f.io.rejectedByUID = [:]
        m.send(.unblock)
        f.flush()
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && f.io.levels["a"] == original)
        m.disableAndRestore()
        f.flush()
        try check(m.snapshot.waiting.isEmpty && !f.io.writes.contains { $0.uid == "c" })
    }
    test("M01 native mute, unmute, external mute") { f in
        let s = try f.engine()
        try check(s.reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        try check(f.io.writes == [.init("a", mute, 1)])
        try check(s.reconcile(one, selectedUIDs: ["a"], target: .live) == .live)
        f.io.levels["a"]?[mute] = 1
        let result = s.reconcile(one, selectedUIDs: ["a"], target: .live)
        try check(result == .error(["\(one.devices[0].name) — Cannot confirm the microphone is unmuted"]))
        try check(f.io.writes == [.init("a", mute, 1), .init("a", mute, 0)])
    }
    test("An expired unmute request identifies the mic and leaves it muted") { f in
        let s = try f.engine()
        f.io.levels["a"]?[mute] = 1
        let result = s.reconcile(one, targets: ["a": .live], restoring: [], disabled: false,
                                 dualMuteUIDs: [], now: 0, mayOpen: { _ in false })
        try check(result == .error(["\(a.name) — Unmute request expired"]))
        try check(f.io.writes.isEmpty && f.io.levels["a"]?[mute] == 1)
    }
    test("M02 rejected mute falls back to gain") { f in
        f.io.rejected = [mute]
        try check(try f.engine().reconcile(one, selectedUIDs: ["a"], target: .muted) == .muted)
        try check(f.io.writes == [.init("a", mute, 1), .init("a", gain, 0)])
    }
    test("M03 readback waits 200 ms before fallback") { f in
        let s = try f.engine()
        f.io.ignored = [mute]
        for t in [0.0, 0.199] {
            guard case .error = s.reconcile(one, selectedUIDs: ["a"], target: .muted, now: t) else {
                throw Failure("false success")
            }
            try check(s.awaitingReadback && f.io.levels["a"]?[gain] == 0.75)
        }
        try check(s.reconcile(one, selectedUIDs: ["a"], target: .muted, now: 0.2) == .muted)
        try check(f.io.writes.last == .init("a", gain, 0))
    }
    test("M04 dual is per UID, Blocked forces both") { f in
        let s = try f.engine()
        try check(s.reconcile(both, selectedUIDs: ["a", "b"], target: .muted, dualMuteUIDs: ["a"]) == .muted)
        try check(s.dualMutedUIDs == ["a"] && f.io.levels["b"]?[gain] == 0.5)
        try check(s.reconcile(both, selectedUIDs: ["a", "b"], target: .blocked) == .muted)
        try check(s.dualMutedUIDs == ["a", "b"] && f.io.levels["b"]?[gain] == 0)
    }
    test("M05 channel originals survive object change") { f in
        let s = try f.engine()
        let l = Control(.volume, 1), r = Control(.volume, 2)
        f.io.levels["a"] = [l: 0.25, r: 0.9]
        let stereo = Inventory(devices: [mic(channels: 2)])
        try check(s.reconcile(stereo, selectedUIDs: ["a"], target: .muted) == .muted)
        try check(f.io.levels["a"] == [l: 0, r: 0])
        let moved = Inventory(devices: [mic(object: 99, channels: 2)])
        try check(s.reconcile(moved, selectedUIDs: ["a"], target: .live) == .live)
        try check(f.io.levels["a"] == [l: 0.25, r: 0.9])
    }
    test("M06 independent failures and incomplete inventory") { f in
        let s = try f.engine()
        f.io.levels["a"] = [:]
        guard case .error = s.reconcile(both, selectedUIDs: ["a", "b"], target: .muted) else {
            throw Failure("missing error")
        }
        try check(s.deviceStates["b"] == .muted && f.io.levels["b"]?[mute] == 1)
        let missing = Inventory(devices: [], issues: ["scan failed"])
        try check(s.reconcile(missing, selectedUIDs: ["a"], target: .muted) == .error(["scan failed"]))
    }
    test("M07 no default selection, reassert on reconnect") { f in
        let s = try f.engine()
        let input = Inventory(devices: [mic(primary: true)])
        try check(s.reconcile(input, selectedUIDs: [], target: .muted) == .idle && f.io.writes.isEmpty)
        for target in [Target.muted, .blocked] {
            try check(s.reconcile(input, selectedUIDs: ["a"], target: target) == .muted)
            try check(s.reconcile(empty, selectedUIDs: ["a"], target: target) == .noDevice)
            f.io.levels["a"] = [mute: 0, gain: 0.6]
            try check(s.reconcile(input, selectedUIDs: ["a"], target: target) == .muted)
            try check(f.io.levels["a"]?[mute] == 1)
            if target == .blocked { try check(f.io.levels["a"]?[gain] == 0) }
        }
    }
}
