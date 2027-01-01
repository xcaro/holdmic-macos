import Foundation
import HoldMicCore
import HoldMicMac

func compatibilityBehavior() {
    test("C01 defaults, settings types and round trip") { f in
        let m = try f.launch()
        try check(m.shortcut == .rightOption && m.onlyWhenAlone && m.machine.mode == .pushToTalk)
        try check(m.showHUD && !m.playSounds && !m.alwaysShowHUDWhileLive && m.delay == 0.15)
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
        m.alwaysShowHUDWhileLive = true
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
        try check(!next.showHUD && next.playSounds && next.alwaysShowHUDWhileLive && next.delay == 0.35)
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

        m.globalDualMute = true
        f.flush()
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
        f.flush(one)
        f.io.levels["b"] = [mute: 0, gain: 0.5]
        f.flush(both)
        try check(m.snapshot.dualMutedUIDs == ["b"] && f.io.levels["a"] == [mute: 0, gain: 0.75])
        m.send(.open)
        f.flush()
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
}
