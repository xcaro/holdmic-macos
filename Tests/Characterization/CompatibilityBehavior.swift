import Foundation
import Combine
import HoldMicCore
import HoldMicMac

@MainActor
func compatibilityBehavior() {
    test("C10 watchdog status publisher only reports the current session") { f in
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        try f.prepareSession()
        let session = try SessionCoordinator(folder: f.folder, defaults: f.defaults, session: f.audio,
                                             keys: f.keys, clock: f.clock.read, automatic: false, watchdog: f.watchdog)
        var statuses = [WatchdogStatus]()
        let subscription = session.$watchdogStatus.sink { statuses.append($0) }
        defer { subscription.cancel() }
        f.flush()
        session.setPrivacy(true)
        f.flush()
        try check(statuses.last == .armed)
        session.setPrivacy(false)
        try check(statuses.last == .off)
        statuses = []
        f.flush()
        f.helper.fail = true
        session.setPrivacy(true)
        f.flush()
        try check(!statuses.contains(.armed) && statuses.last == .retrying)
    }
    test("C09 explicit per-device targets still work without a separate selection") { f in
        let engine = try f.engine()
        let state = engine.reconcile(both, targets: ["a": .muted, "b": .blocked], restoring: [],
                                     disabled: false, dualMuteUIDs: [], now: f.clock.now)
        try check(state == .muted && engine.dualMutedUIDs == ["b"])
        try check(f.io.levels["a"] == [mute: 1, gain: 0.75] && f.io.levels["b"] == [mute: 1, gain: 0])
    }
    test("C01 defaults, settings types and round trip") { f in
        let m = try f.launch()
        try check(m.shortcut == .rightOption && m.onlyWhenAlone && m.machine.mode == .pushToTalk)
        try check(m.showHUD && !m.playSounds && m.hudVisibility == .auto && m.delay == 0.15)
        try check(m.muteSound == .basso && m.unmuteSound == .tink)
        try check(m.hudLayout == HUDLayout() && m.hudStyle == .defaultStyle && m.menuBarStyle == .cornerDot)
        try check(m.menuBarSymbol == .microphone && m.menuBarMotion == .blink)
        try check(m.hudLayout.scale == 1)
        m.setOnlyWhenAlone(false)
        m.setShortcut(.function)
        m.configure(.hybrid)
        m.hudStyle = .flat
        m.hudLayout = HUDLayout(vertical: .bottom, horizontal: .right)
        m.hudLayout.scale = 1.25
        m.hudLayout.followsMenuBarIcon = true
        try check(m.hudStyle == .flat)
        m.showHUD = false
        m.muteSound = .morse
        m.unmuteSound = .none
        m.playSounds = true
        m.hudVisibility = .whileLive
        m.menuBarStyle = .badge
        m.menuBarSymbol = .waveform
        m.menuBarMotion = .steady
        m.delay = 0.35
        m.setDualMute(m.snapshot.microphones[0], true)
        f.flush()
        try check(f.defaults.stringArray(forKey: "dualMuteInputs") == ["a"])
        try check(f.defaults.data(forKey: "shortcut") != nil && f.defaults.string(forKey: "mode") == "Hybrid")
        try check(f.defaults.object(forKey: "releaseDelay") as? Double == 0.35)
        try check(f.defaults.string(forKey: "hudHorizontal") == "right" && f.defaults.string(forKey: "hudVertical") == "bottom")
        try check(f.defaults.string(forKey: "menuBarStyle") == "badge")
        try check(f.defaults.string(forKey: "menuBarSymbol") == "waveform" && f.defaults.string(forKey: "menuBarMotion") == "steady")
        m.stop()
        let next = try f.launch(selected: nil)
        try check(next.shortcut == .function && !next.onlyWhenAlone && next.machine.mode == .hybrid)
        try check(!next.showHUD && next.playSounds && next.hudVisibility == .whileLive && next.delay == 0.35)
        try check(next.muteSound == .morse && next.unmuteSound == .none)
        try check(next.hudLayout == m.hudLayout && next.hudStyle == .flat && next.menuBarStyle == .badge)
        try check(next.menuBarSymbol == .waveform && next.menuBarMotion == .steady)
        try check(next.hudLayout.scale == 1.25)
        next.hudStyle = .frostedGlass
        next.hudLayout.followsMenuBarIcon = false
        try check(next.hudStyle == .frostedGlass && HUDStyle.load(from: f.defaults) == .frostedGlass)
    }
    test("C02 selection by UID, adding mutes Live group") { f in
        f.io.inputs = both
        f.defaults.set(["x"], forKey: "dualMuteInputs")
        let m = try f.launch()
        try check(m.snapshot.dualMuteUIDs.isEmpty)
        m.send(.open)
        f.flush()
        m.setControlled(m.snapshot.microphones[1], true)
        f.flush()
        try check(f.defaults.dictionary(forKey: "controlledInputs") as? [String: String] == ["a": "A", "b": "B"])
        try check(m.machine.target == .muted && m.snapshot.deviceStates == ["a": .muted, "b": .muted])
        m.setControlled(m.snapshot.microphones[1], false)
        f.flush()
        try check(f.io.levels["b"]?[mute] == 0 && m.snapshot.selection.uids == ["a"])
    }
    test("C03 global dual mute preserves individual settings across relaunch") { f in
        f.io.inputs = both
        f.defaults.set(["a"], forKey: "dualMuteInputs")
        let m = try f.launch(selected: ["a": "A", "b": "B"])
        try check(!m.globalDualMute && m.snapshot.dualMutedUIDs == ["a"])
        try check(m.snapshot.microphones.map(m.usesDualMute) == [true, false])

        m.globalDualMute = true
        f.flush()
        try check(m.snapshot.microphones.map(m.usesDualMute) == [true, true])
        try check(m.globalDualMute && m.snapshot.dualMutedUIDs == ["a", "b"])
        try check(f.io.levels["b"] == [mute: 1, gain: 0])
        try check(try RecoveryLog(url: f.file).journal.dualMuteUIDs == ["a", "b"])
        m.setDualMute(m.snapshot.microphones[0], false)
        m.setDualMute(m.snapshot.microphones[1], true)
        f.flush()
        try check(m.snapshot.dualMuteUIDs == ["a"] && f.defaults.stringArray(forKey: "dualMuteInputs") == ["a"])

        m.terminationReason = .userQuit
        m.stop()
        let next = try f.launch(selected: nil)
        try check(next.globalDualMute && next.snapshot.dualMuteUIDs == ["a"])
        try check(next.snapshot.dualMutedUIDs == ["a", "b"])
        next.globalDualMute = false
        f.flush()
        try check(next.snapshot.microphones.map(next.usesDualMute) == [true, false])
        try check(!next.globalDualMute && next.snapshot.dualMutedUIDs == ["a"])
        try check(try RecoveryLog(url: f.file).journal.dualMuteUIDs == ["a"])
        try check(f.io.levels["b"] == [mute: 1, gain: 0])
        next.send(.open)
        f.flush()
        next.send(.mute)
        f.flush()
        try check(f.io.levels["a"]?[gain] == 0 && f.io.levels["b"]?[gain] == 0.5)
    }
    test("C04 global dual mute follows selection and reconnects without changing Live") { f in
        f.io.inputs = both
        let m = try f.launch(selected: [:])
        m.globalDualMute = true
        f.flush()
        try check(m.globalDualMute && f.io.writes.isEmpty)
        m.setControlled(m.snapshot.microphones[1], true)
        f.flush()
        try check(m.snapshot.dualMutedUIDs == ["b"] && m.snapshot.dualMuteUIDs.isEmpty)
        try check(m.snapshot.microphones.map(m.usesDualMute) == [false, true])
        f.flush(one)
        f.io.levels["b"] = [mute: 0, gain: 0.5]
        f.flush(both)
        try check(m.snapshot.dualMutedUIDs == ["b"] && f.io.levels["a"] == [mute: 0, gain: 0.75])
        m.send(.open)
        f.flush()
        try check(m.snapshot.microphones.map(m.usesDualMute) == [false, true])
        let writes = f.io.writes
        m.globalDualMute = false
        f.flush()
        try check(m.snapshot.audio == .live && f.io.writes == writes && m.snapshot.dualMuteUIDs.isEmpty)
        m.setDualMute(m.snapshot.microphones[1], true)
        f.flush()
        try check(m.snapshot.dualMuteUIDs == ["b"])
    }
    test("C05 unsupported menu bar settings fall back to defaults") { f in
        f.defaults.set("circle", forKey: "menuBarStyle")
        f.defaults.set("unknown", forKey: "menuBarSymbol")
        f.defaults.set("unknown", forKey: "menuBarMotion")
        let m = try f.launch()
        try check(m.menuBarStyle == .cornerDot)
        try check(m.menuBarSymbol == .microphone && m.menuBarMotion == .blink)
    }
    test("C06 previous Pulse preference uses Blink") { f in
        f.defaults.set("pulse", forKey: "menuBarMotion")
        let m = try f.launch()
        try check(m.menuBarMotion == .blink)
    }
    test("C07 automatic selection keeps manual choices and dual mute independent") { f in
        let saved = ["a": "Saved A", "offline": "USB mic"]
        f.defaults.set(["a"], forKey: "dualMuteInputs")
        let m = try f.launch(selected: saved)
        try check(!m.controlAllInputs && !m.globalDualMute)
        m.send(.open)
        f.flush()
        m.controlAllInputs = true
        f.flush()
        try check(m.machine.target == .muted && m.snapshot.dualMutedUIDs == ["a"])
        let unsupported = InputDevice(object: 3, uid: "c", name: "C", channels: 1, supportsControl: false)
        f.flush(Inventory(devices: [a, b, unsupported]))
        try check(f.observer.watched == ["a", "b", "offline"] && !m.snapshot.microphones[2].selected)
        try check(m.snapshot.microphones.allSatisfy { !m.canToggle($0) })
        try check(f.io.levels["b"] == [mute: 1, gain: 0.5])
        m.setControlled(m.snapshot.microphones[0], false)
        m.setDualMute(m.snapshot.microphones[0], false)
        m.setDualMute(m.snapshot.microphones[1], true)
        f.flush()
        try check(m.snapshot.dualMuteUIDs == ["a"] && m.snapshot.dualMutedUIDs == ["a"])
        try check(f.defaults.dictionary(forKey: "controlledInputs") as? [String: String] == saved)
        try check(f.defaults.stringArray(forKey: "dualMuteInputs") == ["a"])

        m.globalDualMute = true
        f.flush()
        try check(m.snapshot.dualMutedUIDs == ["a", "b"] && f.io.levels["b"]?[gain] == 0)
        try check(try RecoveryLog(url: f.file).journal.dualMuteUIDs == ["a", "b", "offline"])
        m.terminationReason = .userQuit
        m.stop()
        let next = try f.launch(selected: nil)
        try check(next.controlAllInputs && next.globalDualMute && next.snapshot.dualMutedUIDs == ["a", "b"])
        next.controlAllInputs = false
        f.flush()
        try check(!next.controlAllInputs && next.snapshot.selection.names == saved && next.globalDualMute)
        try check(next.canToggle(next.snapshot.microphones[1]) && f.io.levels["b"] == [mute: 0, gain: 0.5])
        try check(try RecoveryLog(url: f.file).journal.dualMuteUIDs == ["a", "offline"])
        next.globalDualMute = false
        f.flush()
        try check(next.snapshot.dualMuteUIDs == ["a"] && next.snapshot.dualMutedUIDs == ["a"])
    }
    test("C08 global dual mute covers new mics before joining Live") { f in
        let m = try f.launch()
        m.globalDualMute = true
        m.controlAllInputs = true
        f.flush()
        m.send(.open)
        f.flush()
        try f.io.checkVerifiedJoin("b", dual: true) {
            f.flush(Inventory(devices: [a, mic("b", object: 2, primary: true)]))
        }
        try check(m.snapshot.deviceStates == ["a": .live, "b": .live] && m.snapshot.dualMutedUIDs.isEmpty)
        try check(f.io.levels["b"] == [mute: 0, gain: 0.5])
        m.globalDualMute = false
        f.flush()
        try check(m.controlAllInputs && m.snapshot.dualMutedUIDs.isEmpty && f.io.levels["b"]?[mute] == 0)
        m.send(.open)
        f.flush()
        try check(f.io.levels["b"] == [mute: 0, gain: 0.5])
        m.send(.mute)
        f.flush()
        try check(f.io.levels["b"] == [mute: 1, gain: 0.5])
    }
}
