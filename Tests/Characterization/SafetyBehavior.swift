import Foundation
@testable import HoldMicCore
@testable import HoldMicMac
import AppKit

private let primaryB = Inventory(devices: [a, mic("b", object: 3, primary: true)])
private let secondaryB = Inventory(devices: [a, mic("b", object: 3)])

private func twoLive(_ f: Fixture) throws -> Model {
    f.io.inputs = both
    let m = try f.launch(selected: ["a": "A", "b": "B"])
    m.send(.open)
    f.flush()
    try check(m.snapshot.audio == .live)
    return m
}

func safetyBehavior() {
    test("A7 waiting B is muted but cannot confirm Block for offline A") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        f.flush(one)
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush(Inventory(devices: [b]))
        m.send(.block)
        f.flush()
        try check(m.snapshot.waiting == ["b"] && m.snapshot.deviceStates["b"] == .muted)
        try check(m.indicator == .noDevice && m.hudFeedback?.state != .blocked)
        m.send(.unblock)
        f.flush(both)
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live && m.snapshot.mixedSummary == nil)
        try check(m.snapshot.selectionSummary == "A" && f.io.levels["b"]?[mute] == 1)
    }
    test("A7 waiting input alone leaves an empty group idle and still reports errors") { f in
        let m = try f.launch()
        f.flush(empty)
        m.setControlled(m.snapshot.microphones[0], false)
        f.flush(one)
        try check(m.indicator == .idle && m.snapshot.waiting == ["a"])
        f.io.unreadable = [mute, gain]
        f.flush(one)
        try check(m.indicator == .error)
    }
    test("A6 a shortcut cannot open a returning input before its first verified mute") { f in
        let m = try f.launch()
        f.flush(empty)
        f.io.unreadable = [mute, gain]
        f.io.levels["a"] = [mute: 1, gain: 0.65]
        f.io.writes = []
        f.flush(one)
        try check(m.indicator == .error)
        f.io.unreadable = []
        m.send(.down)
        f.flush()
        try check(!f.io.writes.contains(.init("a", mute, 0)))
        m.send(.up)
        f.flush(one)
        try check(m.snapshot.audio == .muted)
        m.send(.down)
        f.flush()
        try check(m.snapshot.audio == .live)
    }
    test("A6 Go Live skips unconfirmed B without holding back A") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        f.flush(one)
        f.io.levels["b"]?[mute] = 0
        f.io.ignored = [mute, gain]
        f.flush(both)
        guard case .error = m.snapshot.deviceStates["b"] else { throw Failure("unverified mute") }
        f.io.ignored = []
        f.io.writes = []
        m.send(.open)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        try check(!f.io.writes.contains(.init("b", mute, 0)))
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live)
    }
    test("A5 release deadline still mutes A while confirming removal of B") { f in
        f.io.inputs = both
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        m.send(.down)
        f.flush()
        m.send(.up)
        try check(m.machine.deadline != nil && m.snapshot.audio == .live)
        var mutedInDialog = false
        m.confirmDeselect = { [unowned m] in
            f.clock.advance(5)
            m.send(.timer)
            m.send(.open)
            f.flush()
            mutedInDialog = m.machine.deadline == nil && f.io.levels["a"]?[mute] == 1
            return false
        }
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(mutedInDialog && m.snapshot.audio == .muted)
        try check(m.snapshot.selection.uids == ["a", "b"])
    }
    test("S01 migration with Blocked and unselected records") { f in
        let legacy: Originals = [
            "a": [Original(control: gain, value: 0.65, used: true), Original(control: mute, value: 0, used: true)],
            "b": [Original(control: mute, value: 0, used: true)]
        ]
        try JSONEncoder().encode(legacy).write(to: f.file)
        f.defaults.set(true, forKey: "blocked")
        f.io.levels["a"] = [mute: 1, gain: 0]
        f.io.inputs = both
        let m = try f.launch()
        let log = try RecoveryLog(url: f.file)
        try check(!m.recovering && m.machine.intent == .blocked && log.journal.version == 2)
        try check(log.journal.blocked && log.journal.selectedUIDs == ["a"] && log.journal.waiting == ["b"])
        try check(log.entries["a"] == legacy["a"] && f.io.levels["b"]?[mute] == 1)
        m.restoreWaiting("b")
        f.flush()
        try check(f.io.levels["b"]?[mute] == 1 && !m.canRestore)
        m.send(.unblock)
        f.flush()
        try check(m.machine.target == .muted && !f.defaults.bool(forKey: "blocked"))
        m.disableAndRestore()
        f.flush()
        try check(f.io.levels["a"] == [mute: 0, gain: 0.65] && f.io.levels["b"]?[mute] == 0)
    }
    test("S02 unknown versions and invalid legacy originals remain byte-identical") { f in
        let legacy: Originals = ["a": [.init(control: mute, value: 0.5, used: true)]]
        let json = try JSONEncoder().encode(Journal())
        var bad = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        bad["version"] = 99
        for bytes in [try JSONEncoder().encode(legacy), try JSONSerialization.data(withJSONObject: bad)] {
            try bytes.write(to: f.file)
            try check((try? f.launch()) == nil)
            try check(try Data(contentsOf: f.file) == bytes && f.io.writes.isEmpty)
        }
    }
    test("S03 crash before rename and after baseline commit") { f in
        let store = try RecoveryLog(url: f.file)
        try store.update { $0.lifecycle = .active; $0.enabled = true }
        let previous = try Data(contentsOf: f.file)
        store.beforeRename = { throw Failure("interrupted") }
        let s = Silencer(io: f.io, log: store)
        guard case .error = s.reconcile(one, selectedUIDs: ["a"], target: .blocked) else { throw Failure("save") }
        try check(try Data(contentsOf: f.file) == previous && f.io.writes.isEmpty)
        store.beforeRename = nil
        f.io.beforeWrite = { throw Failure("power failure") }
        _ = s.reconcile(one, selectedUIDs: ["a"], target: .blocked)
        let persisted = try RecoveryLog(url: f.file)
        try check(persisted.journal.generation > 1 && persisted.entries["a"]?.count == 2 && f.io.writes.isEmpty)
        try check(try FileManager.default.contentsOfDirectory(atPath: f.folder.path) == ["recovery.json"])
    }
    test("S04 incompatible channels retain originals without writes") { f in
        let m = try f.launch()
        f.io.writes.removeAll()
        f.flush(Inventory(devices: [mic(object: 3, channels: 2)]))
        guard case .error = m.snapshot.audio else { throw Failure("channels") }
        m.disableAndRestore()
        f.flush()
        try check(m.snapshot.waiting == ["a"] && f.io.writes.isEmpty)
        try check(try RecoveryLog(url: f.file).journal.devices["a"]?.channels == 1)
    }
    for reason in [TerminationReason.logout, .shutdown, .restart, .unexpected, .updating] {
        for blocked in [false, true] {
            test("S05 \(reason) blocked=\(blocked)") { f in
                f.defaults.set(blocked, forKey: "blocked")
                let m = try f.launch()
                if !blocked { m.send(.open); f.flush() }
                m.terminationReason = reason
                m.stop()
                let log = try RecoveryLog(url: f.file)
                let restore = !blocked && [.logout, .shutdown, .restart].contains(reason)
                try check(log.journal.terminationReason == reason && log.journal.blocked == blocked)
                try check(log.journal.lifecycle == (restore ? .completed : .preservingMute))
                try check(f.io.levels["a"]?[mute] == (restore ? 0 : 1))
                try check(log.entries.isEmpty == restore)
                if blocked { try check(f.io.levels["a"]?[gain] == 0 && !f.io.writes.contains(.init("a", mute, 0))) }
            }
        }
    }
    test("S06 power-off cancelled before actual termination") { f in
        let m = try f.launch()
        let center = NotificationCenter()
        let monitor = SystemEventMonitor(center: center)
        monitor.interrupted = { m.send(.interrupted) }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.willPowerOffNotification] {
            m.send(.down)
            f.flush()
            try check(m.snapshot.audio == .live)
            center.post(name: name, object: nil)
            m.send(.up)
            f.flush()
            try check(m.snapshot.audio == .muted && m.machine.deadline == nil)
            try check(try RecoveryLog(url: f.file).journal.lifecycle == .active)
        }
    }
    test("S07 recovery still pending when system terminates") { f in
        let first = try f.launch()
        first.send(.block)
        f.flush()
        f.io.levels["a"] = [mute: 0, gain: 0.25]
        let m = try f.launch()
        try check(m.recovering && m.machine.intent == .blocked && f.io.levels["a"] == [mute: 1, gain: 0])
        m.send(.unblock)
        m.send(.open)
        f.flush()
        try check(m.machine.intent == .blocked)
        m.terminationReason = .logout
        m.stop()
        try check(f.io.levels["a"] == [mute: 1, gain: 0])
        let next = try f.launch()
        next.disableAndRestore()
        f.flush()
        try check(f.io.levels["a"] == [mute: 0, gain: 0.75] && f.defaults.bool(forKey: "blocked"))
    }
    for time in [0.0, 1.0, 2.9, 3.0, 3.1] {
        test("S08 reconnect Default at \(time)s") { f in
            let m = try twoLive(f)
            f.flush(one)
            f.io.writes = []
            if time > 0 {
                f.flush(secondaryB)
                f.clock.advance(0.1)
                f.flush(secondaryB)
                f.clock.advance(time - 0.1)
            }
            f.flush(primaryB)
            try check(f.io.writes.first == .init("b", mute, 1))
            try check(f.io.writes.count == (time < 3 ? 2 : 1))
            try check(m.snapshot.deviceStates["b"] == (time < 3 ? .live : .muted))
            m.send(.mute)
            f.flush()
            try check(m.snapshot.deviceStates == ["a": .muted, "b": .muted])
        }
    }
    test("S09 default during delayed readback is ineligible after deadline") { f in
        let m = try twoLive(f)
        f.flush(one)
        f.io.ignored = [mute, gain]
        f.io.writes = []
        f.flush(primaryB)
        guard case .error = m.snapshot.audio else { throw Failure("false confirmation") }
        try check(m.indicator == .live && m.snapshot.deviceStates["a"] == .live)
        f.clock.advance(3.1)
        f.io.ignored = []
        f.flush(primaryB)
        try check(m.snapshot.audio == .mixed && !f.io.writes.contains(.init("b", mute, 0)))
    }
    test("S10 last Live disconnect and interrupted window") { f in
        let m = try twoLive(f)
        f.flush(one)
        f.flush(secondaryB)
        f.flush(Inventory(devices: [primaryB.devices[1]]))
        f.flush(both)
        try check(m.machine.target == .muted && m.snapshot.audio == .muted)
        m.send(.open)
        f.flush()
        f.flush(one)
        f.flush(secondaryB)
        m.send(.interrupted)
        f.flush(primaryB)
        try check(m.snapshot.audio == .muted && f.io.levels["b"]?[mute] == 1)
    }
    test("S11 cancel and confirm only affect the chosen microphone") { f in
        let m = try twoLive(f)
        var seen = false
        m.confirmDeselect = {
            seen = f.io.levels["a"]?[mute] == 0 && f.io.levels["b"]?[mute] == 1
            return false
        }
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(seen && m.snapshot.selection.uids == ["a", "b"] && m.snapshot.audio == .mixed)
        m.confirmDeselect = { true }
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(m.snapshot.selection.uids == ["a"] && m.snapshot.audio == .live && f.io.levels["b"]?[mute] == 0)
        try check(try RecoveryLog(url: f.file).journal.devices["b"] == nil)
    }
    test("S12 offline Quit keeps originals through Disabled reconnect") { f in
        let m = try f.launch()
        f.flush(empty)
        m.terminationReason = .userQuit
        m.stop()
        f.defaults.set(true, forKey: "disabled")
        let next = try f.launch()
        f.io.levels["a"]?[mute] = 0
        f.flush(one)
        try check(!next.enabled && next.snapshot.waiting == ["a"] && f.io.levels["a"]?[mute] == 1)
        next.restoreWaiting("a")
        f.flush()
        try check(f.io.levels["a"]?[mute] == 0 && next.snapshot.waiting.isEmpty)
    }
    test("S13 session lock excludes a second writer") { f in
        let first = SessionLock(folder: f.folder)
        try check(first != nil)
        try withExtendedLifetime(first) { try check(SessionLock(folder: f.folder) == nil) }
    }
    test("S14 a mic first seen during Go Live cannot inherit it on reconnect") { f in
        let m = try f.launch()
        m.controlAllInputs = true
        f.flush()
        f.io.inputs = both
        m.send(.open)
        f.flush()
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        f.flush(one)
        f.flush(primaryB)
        try check(m.snapshot.deviceStates == ["a": .live, "b": .muted])
        try check(!f.io.writes.contains(.init("b", mute, 0)))
        m.send(.open)
        f.flush()
        try check(m.snapshot.audio == .live)
        f.flush(one)
        f.flush(primaryB)
        try check(m.snapshot.audio == .live)
    }
    test("S15 switching the selection policy while disabled does not touch hardware") { f in
        f.defaults.set(true, forKey: "disabled")
        let m = try f.launch()
        var prompted = false
        m.confirmRestoreAutomaticInputs = { _ in prompted = true; return false }
        m.controlAllInputs = true
        f.flush(both)
        try check(m.controlAllInputs && m.snapshot.selection.uids == ["a", "b"])
        m.controlAllInputs = false
        f.flush()
        try check(!m.controlAllInputs && m.snapshot.selection.uids == ["a"])
        try check(!prompted && f.io.writes.isEmpty && !m.enabled)
    }
    test("S16 cancel keeps automatic mics muted and a reconnect invalidates confirmation") { f in
        f.io.inputs = both
        let m = try f.launch()
        m.controlAllInputs = true
        f.flush()
        m.send(.open)
        f.flush()
        var asked = [String]()
        m.confirmRestoreAutomaticInputs = { devices in
            if f.io.levels["a"]?[mute] == 0 && f.io.levels["b"]?[mute] == 1 {
                asked = devices.map(\.uid)
            }
            return false
        }
        m.controlAllInputs = false
        f.flush()
        try check(asked == ["b"] && m.controlAllInputs && m.snapshot.audio == .mixed)
        m.confirmRestoreAutomaticInputs = { _ in
            f.flush(one)
            f.flush(both)
            return true
        }
        f.io.writes = []
        m.controlAllInputs = false
        f.flush()
        try check(!m.controlAllInputs && m.snapshot.selection.uids == ["a"] && m.snapshot.waiting == ["b"])
        try check(!f.io.writes.contains(.init("b", mute, 0)))
        m.restoreWaiting("b")
        f.flush()
        try check(m.snapshot.waiting.isEmpty && f.io.levels["b"]?[mute] == 0)
    }
    test("S17 automatic mics released offline still require an explicit restore") { f in
        f.io.inputs = both
        let m = try f.launch()
        m.controlAllInputs = true
        f.flush(one)
        m.controlAllInputs = false
        f.flush(both)
        try check(m.snapshot.selection.uids == ["a"] && m.snapshot.waiting == ["b"])
        m.controlAllInputs = true
        f.flush()
        m.restoreWaiting("b")
        m.send(.open)
        f.flush()
        try check(!m.canRestore && m.snapshot.deviceStates == ["a": .live, "b": .muted])
        m.controlAllInputs = false
        f.flush()
        try check(m.canRestore && m.snapshot.waiting == ["b"])
        m.restoreWaiting("b")
        f.flush()
        try check(m.snapshot.waiting.isEmpty && f.io.levels["b"]?[mute] == 0)
    }
}
