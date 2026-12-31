import Foundation
import HoldMicCore
import HoldMicMac

func compatibilityBehavior() {
    test("C01 defaults, settings types and round trip") { f in
        let m = try f.launch()
        try check(m.shortcut == .rightOption && m.onlyWhenAlone && m.machine.mode == .pushToTalk)
        try check(m.showHUD && !m.playSounds && !m.alwaysShowHUDWhileLive && m.delay == 0.15)
        try check(m.hudLayout == HUDLayout() && m.hudStyle == .defaultStyle && m.menuBarStyle == .cornerDot)
        m.setOnlyWhenAlone(false)
        m.setShortcut(.function)
        m.configure(.hybrid)
        m.hudStyle = .flat
        m.hudLayout = HUDLayout(vertical: .bottom, horizontal: .right)
        m.showHUD = false
        m.playSounds = true
        m.alwaysShowHUDWhileLive = true
        m.menuBarStyle = .circle
        m.delay = 0.35
        m.setDualMute(m.snapshot.microphones[0], true)
        f.flush()
        try check(f.defaults.stringArray(forKey: "dualMuteInputs") == ["a"])
        try check(f.defaults.data(forKey: "shortcut") != nil && f.defaults.string(forKey: "mode") == "Hybrid")
        try check(f.defaults.object(forKey: "releaseDelay") as? Double == 0.35)
        try check(f.defaults.string(forKey: "hudHorizontal") == "right" && f.defaults.string(forKey: "hudVertical") == "bottom")
        m.stop()
        let next = try f.launch(selected: nil)
        try check(next.shortcut == .function && !next.onlyWhenAlone && next.machine.mode == .hybrid)
        try check(!next.showHUD && next.playSounds && next.alwaysShowHUDWhileLive && next.delay == 0.35)
        try check(next.hudLayout == m.hudLayout && next.hudStyle == .flat && next.menuBarStyle == .circle)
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
}
