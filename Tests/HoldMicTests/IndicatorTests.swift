import XCTest
import AppKit
import HoldMicCore
import HoldMicMac

final class IndicatorTests: XCTestCase {
    func testHotkeyChangesIconAndHUDTogetherOnlyOnConfirmation() {
        var machine = TalkMachine(mode: .pushToTalk)
        var display = MicrophonePresentation()
        var snapshot = Snapshot()
        snapshot.target = .muted
        snapshot.audio = .muted
        func refresh(_ now: TimeInterval, _ icon: Indicator, _ hud: Indicator, persistent: Bool, current: Bool = true) {
            display.update(machine: machine, snapshot: snapshot, now: now, current: current)
            XCTAssertEqual(display.indicator, icon)
            XCTAssertEqual(display.hudFeedback?.state, hud)
            XCTAssertEqual(display.hudFeedback?.persistent, persistent)
            XCTAssertEqual(display.feedback?.state, current && !snapshot.awaitingReadback ? hud : nil)
        }

        refresh(0, .standby, .muted, persistent: false)
        machine.handle(.down, now: 1)
        refresh(1, .standby, .muted, persistent: false, current: false)
        snapshot.target = .live
        snapshot.audio = .error(["Awaiting readback"])
        snapshot.awaitingReadback = true
        refresh(1.008, .standby, .muted, persistent: false)
        snapshot.audio = .live
        snapshot.awaitingReadback = false
        refresh(1.020, .live, .live, persistent: true)
        XCTAssertNil(display.deadline)

        machine.handle(.up, now: 2, delay: 0.15)
        refresh(2, .live, .live, persistent: true)
        // A group with at least one live mic still shows Live.
        snapshot.audio = .mixed
        refresh(2.1, .live, .live, persistent: true)
        machine.handle(.timer, now: 2.16)
        refresh(2.16, .live, .live, persistent: true, current: false)
        snapshot.target = .muted
        snapshot.audio = .muted
        refresh(2.17, .standby, .muted, persistent: false)
        XCTAssertNil(display.deadline)
    }

    func testPendingMuteExpiresAndDoesNotHideFailuresOrDisconnects() throws {
        for result in [AudioState.error(["USB"]), .noDevice, .idle] {
            var machine = TalkMachine(mode: .pushToMute)
            machine.handle(.open, now: 0)
            var display = MicrophonePresentation()
            var snapshot = Snapshot()
            snapshot.target = .live
            snapshot.audio = .live
            display.update(machine: machine, snapshot: snapshot, now: 0)
            machine.handle(.down, now: 1)
            display.update(machine: machine, snapshot: snapshot, now: 1, current: false)
            XCTAssertEqual(display.indicator, .live)
            XCTAssertEqual(display.hudFeedback?.state, .live)
            let deadline = try XCTUnwrap(display.deadline)
            XCTAssertLessThanOrEqual(deadline, 1.080)
            var stalled = display
            stalled.update(machine: machine, snapshot: snapshot, now: deadline, current: false)
            XCTAssertEqual(stalled.indicator, .error)
            XCTAssertNil(stalled.hudFeedback)
            XCTAssertNil(stalled.feedback)
            XCTAssertNil(stalled.deadline)

            snapshot.target = .muted
            snapshot.audio = result
            display.update(machine: machine, snapshot: snapshot, now: 1.005)
            XCTAssertEqual(display.indicator, Indicator(intent: .muted, observed: result))
            XCTAssertEqual(display.hudFeedback, display.feedback)
            XCTAssertNil(display.deadline)
            if case .error = result {
                XCTAssertEqual(display.feedback?.state, .error)
            }
        }
    }

    func testQuickReversalDoesNotFlashAnErrorOrExtendTheWait() {
        var machine = TalkMachine(mode: .pushToTalk)
        var display = MicrophonePresentation()
        var snapshot = Snapshot()
        snapshot.target = .muted
        snapshot.audio = .muted
        display.update(machine: machine, snapshot: snapshot, now: 0)
        machine.handle(.down, now: 1)
        display.update(machine: machine, snapshot: snapshot, now: 1)
        let deadline = display.deadline
        machine.handle(.up, now: 1.010)
        display.update(machine: machine, snapshot: snapshot, now: 1.010)
        XCTAssertEqual(display.deadline, deadline)
        snapshot.target = .live
        snapshot.audio = .live
        display.update(machine: machine, snapshot: snapshot, now: 1.012)
        XCTAssertEqual(display.indicator, .live)
        XCTAssertNil(display.feedback)
        XCTAssertNil(display.hudFeedback)
        snapshot.target = .muted
        snapshot.audio = .muted
        display.update(machine: machine, snapshot: snapshot, now: 1.020)
        XCTAssertEqual(display.indicator, .standby)
        XCTAssertNil(display.deadline)

        machine.handle(.down, now: 2)
        display.update(machine: machine, snapshot: snapshot, now: 2)
        machine.handle(.block, now: 2.010)
        display.update(machine: machine, snapshot: snapshot, now: 2.010)
        XCTAssertEqual(display.indicator, .error)
        XCTAssertNil(display.feedback)
        XCTAssertNil(display.deadline)
    }

    func testToggleReleaseDuringQuickReversalDoesNotClearHUDOrConfirmOldSnapshot() {
        var machine = TalkMachine(mode: .toggle)
        var display = MicrophonePresentation()
        var snapshot = Snapshot()
        snapshot.target = .muted
        snapshot.audio = .muted
        display.update(machine: machine, snapshot: snapshot, now: 0)

        // Both taps finish before a new snapshot arrives.
        let events: [TalkMachine.Event] = [.down, .up, .down, .up]
        for (index, event) in events.enumerated() {
            let now = 1 + Double(index) * 0.010
            machine.handle(event, now: now)
            display.update(machine: machine, snapshot: snapshot, now: now, current: false)
            XCTAssertEqual(display.hudFeedback?.state, .muted)
            XCTAssertNil(display.feedback)
            XCTAssertEqual(display.deadline, 1.060)
        }
        display.update(machine: machine, snapshot: snapshot, now: 1.031, current: true)
        XCTAssertEqual(display.feedback?.state, .muted)
        XCTAssertNil(display.deadline)
    }

    func testToggleDoesNotKeepAnUnconfirmedReadbackPastTheDeadline() throws {
        var machine = TalkMachine(mode: .toggle)
        var display = MicrophonePresentation()
        var snapshot = Snapshot()
        snapshot.target = .muted
        snapshot.audio = .muted
        display.update(machine: machine, snapshot: snapshot, now: 0)
        machine.handle(.down, now: 1)
        display.update(machine: machine, snapshot: snapshot, now: 1)
        let deadline = try XCTUnwrap(display.deadline)
        snapshot.target = .live
        snapshot.audio = .error(["Readback"])
        snapshot.awaitingReadback = true
        display.update(machine: machine, snapshot: snapshot, now: 1.012)
        XCTAssertEqual(display.indicator, .muted)
        display.update(machine: machine, snapshot: snapshot, now: deadline)
        XCTAssertEqual(display.indicator, .error)
        XCTAssertEqual(display.feedback?.state, .error)
        XCTAssertNil(display.deadline)
    }

    func testOptionalSoundsRequireAConfirmedTransitionAndNeverPlayDuringTests() throws {
        var sounds = MicrophoneSounds()
        var machine = TalkMachine(mode: .pushToTalk)
        func cue(_ audio: AudioState) -> MicrophoneFeedback? {
            MicrophoneFeedback(machine: machine, confirmedTarget: machine.target, audio: audio)
        }
        XCTAssertNil(sounds.next(cue(.muted), enabled: false))
        XCTAssertNil(sounds.next(cue(.muted), enabled: true))
        machine.handle(.down, now: 0)
        XCTAssertNil(sounds.next(nil, enabled: true))
        XCTAssertNil(sounds.next(cue(.error(["USB"])), enabled: true))
        let open = try XCTUnwrap(sounds.next(cue(.live), enabled: true))
        XCTAssertEqual(open.name, "Tink")
        XCTAssertNil(sounds.next(cue(.live), enabled: true))
        machine.handle(.block, now: 1)
        let muted = try XCTUnwrap(sounds.next(cue(.muted), enabled: true))
        XCTAssertEqual(muted.name, "Basso")
        machine.handle(.unblock, now: 2)
        XCTAssertNil(sounds.next(cue(.muted), enabled: true))
        machine.handle(.down, now: 3)
        XCTAssertNil(sounds.next(cue(.live), enabled: false))
    }

    func testMuteAndUnmuteSoundsCanBeSelectedIndependently() {
        var machine = TalkMachine(mode: .toggle)
        let muted = MicrophoneFeedback(machine: machine, confirmedTarget: .muted, audio: .muted)
        machine.handle(.open, now: 0)
        let live = MicrophoneFeedback(machine: machine, confirmedTarget: .live, audio: .live)
        var sounds = MicrophoneSounds()
        XCTAssertNil(sounds.next(live, enabled: true))
        for choice in MicrophoneSound.allCases {
            let mute = sounds.next(muted, enabled: true, muteSound: choice, unmuteSound: .purr)
            if choice == .none {
                XCTAssertNil(mute)
            } else {
                XCTAssertEqual(mute?.name, choice.rawValue)
            }
            XCTAssertNil(sounds.next(muted, enabled: true, muteSound: .pop, unmuteSound: .morse))
            XCTAssertEqual(sounds.next(live, enabled: true, muteSound: choice, unmuteSound: .purr)?.name, "Purr")
            XCTAssertEqual(sounds.next(muted, enabled: true, muteSound: .bottle, unmuteSound: choice)?.name, "Bottle")
            let unmute = sounds.next(live, enabled: true, muteSound: .bottle, unmuteSound: choice)
            if choice == .none {
                XCTAssertNil(unmute)
            } else {
                XCTAssertEqual(unmute?.name, choice.rawValue)
            }
            XCTAssertNil(sounds.next(live, enabled: true, muteSound: .pop, unmuteSound: .morse))
        }
    }

    func testFeedbackFollowsConfirmedHardwareThroughReleaseDelay() {
        for mode in [Mode.hybrid, .pushToTalk] {
            checkReleaseFeedback(mode: mode)
        }
    }

    private func checkReleaseFeedback(mode: Mode) {
        var machine = TalkMachine(mode: mode)
        func cue(_ target: Target, _ audio: AudioState) -> MicrophoneFeedback? {
            MicrophoneFeedback(machine: machine, confirmedTarget: target, audio: audio)
        }
        XCTAssertNil(cue(.muted, .idle))
        machine.handle(.down, now: 0)
        XCTAssertNil(cue(.muted, .muted))
        XCTAssertEqual(cue(.live, .error(["USB"]))?.state, .error)
        let holding = cue(.live, .live)
        XCTAssertEqual(holding?.state, .live)
        XCTAssertEqual(holding?.persistent, true)
        machine.handle(.up, now: 1, delay: 0.15)
        XCTAssertEqual(cue(.live, .live), holding)
        machine.handle(.timer, now: 1.2)
        XCTAssertNil(cue(.live, .live))
        XCTAssertEqual(cue(.muted, .muted)?.state, .muted)
        XCTAssertEqual(cue(.muted, .muted)?.persistent, false)
        machine.handle(.block, now: 2)
        XCTAssertNil(cue(.muted, .muted))
        XCTAssertEqual(cue(.blocked, .muted)?.state, .blocked)
        XCTAssertEqual(cue(.blocked, .noDevice)?.state, .noDevice)
    }

    func testAlwaysShowHUDCanChangeDuringLiveWithoutAnotherMicEvent() throws {
        for mode in Mode.allCases {
            var machine = TalkMachine(mode: mode)
            machine.handle(.open, now: 0)
            let cue = try XCTUnwrap(MicrophoneFeedback(machine: machine, confirmedTarget: .live, audio: .live))
            XCTAssertFalse(cue.persistent)
            let pinned = try XCTUnwrap(cue.forHUD(enabled: true, alwaysShowWhileLive: true))
            XCTAssertEqual(pinned.state, .live)
            XCTAssertTrue(pinned.persistent)
            XCTAssertNil(cue.forHUD(enabled: false, alwaysShowWhileLive: true))
            XCTAssertEqual(cue.forHUD(enabled: true, alwaysShowWhileLive: false)?.persistent, false)
        }
    }

    func testAlwaysShowHUDOnlyExtendsConfirmedLiveFeedback() {
        for mode in Mode.allCases {
            var machine = TalkMachine(mode: mode)
            func hud(_ audio: AudioState, alwaysShow: Bool = true) -> MicrophoneFeedback? {
                MicrophoneFeedback(machine: machine, confirmedTarget: machine.target, audio: audio)?
                    .forHUD(enabled: true, alwaysShowWhileLive: alwaysShow)
            }
            machine.handle(.down, now: 0)
            if mode == .pushToMute {
                XCTAssertEqual(hud(.muted)?.persistent, true)
            } else {
                XCTAssertEqual(hud(.live)?.persistent, true)
                XCTAssertEqual(hud(.live, alwaysShow: false)?.persistent, mode == .pushToTalk || mode == .hybrid)
            }
            machine.handle(.up, now: 0.05, delay: 0.15)
            XCTAssertEqual(hud(.live)?.persistent, true)
            XCTAssertEqual(hud(.live, alwaysShow: false)?.persistent, mode == .pushToTalk)
            XCTAssertEqual(hud(.muted)?.persistent, false)
            XCTAssertEqual(hud(.error(["USB"]))?.persistent, false)
            XCTAssertEqual(hud(.noDevice)?.persistent, false)
            machine.handle(.mute, now: 2)
            XCTAssertEqual(hud(.muted)?.persistent, false)
            machine.handle(.block, now: 3)
            XCTAssertEqual(hud(.muted)?.persistent, false)
        }
    }

    func testFeedbackPersistsDuringPushToMuteAndHidesWhenDisabled() {
        var machine = TalkMachine(mode: .pushToMute)
        machine.handle(.down, now: 1)
        XCTAssertEqual(MicrophoneFeedback(machine: machine, confirmedTarget: .muted, audio: .muted)?.persistent, true)
        machine.handle(.up, now: 2)
        XCTAssertEqual(MicrophoneFeedback(machine: machine, confirmedTarget: .live, audio: .live)?.persistent, false)
        machine.handle(.disable, now: 3)
        XCTAssertNil(MicrophoneFeedback(machine: machine, confirmedTarget: .restore, audio: .disabled))
    }

    func testEveryStyleKeepsItsFrameAndRendersAllStatesInBothAppearances() throws {
        for style in MenuBarStyle.allCases {
            let bounds = NSRect(origin: .zero, size: style.size)
            for dark in [false, true] {
                var images: [Indicator: Data] = [:]
                for state in Indicator.allCases {
                    let image = state.statusImage(style: style, dark: dark)
                    XCTAssertEqual(image.size, bounds.size)
                    XCTAssertEqual(image.alignmentRect, bounds)
                    XCTAssertFalse(image.isTemplate)
                    XCTAssertEqual(image.accessibilityDescription, state.rawValue)
                    let data = try XCTUnwrap(image.tiffRepresentation)
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
                    let visible = (0..<bitmap.pixelsWide).contains { x in
                        (0..<bitmap.pixelsHigh).contains { y in
                            (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5
                        }
                    }
                    XCTAssertTrue(visible, "\(style.title) / \(state.rawValue)")
                    images[state] = data
                }
                XCTAssertEqual(images[.standby], images[.muted])
                XCTAssertEqual(Set(images.values).count, Indicator.allCases.count - 1, style.title)
            }
        }
    }

    func testPushToTalkShowsMutedBadgeAtRestAndAfterConfirmedRelease() throws {
        var machine = TalkMachine(mode: .pushToTalk)
        func image(_ audio: AudioState) throws -> Data {
            try XCTUnwrap(Indicator(intent: machine.intent, observed: audio).statusImage.tiffRepresentation)
        }
        let muted = try XCTUnwrap(Indicator.muted.statusImage.tiffRepresentation)
        XCTAssertEqual(try image(.muted), muted)
        machine.handle(.down, now: 0)
        machine.handle(.up, now: 1, delay: 0.15)
        XCTAssertNotEqual(try image(.live), muted)
        machine.handle(.timer, now: 1.2)
        XCTAssertEqual(machine.intent, .standby)
        XCTAssertNotEqual(try image(.live), muted)
        XCTAssertNotEqual(try image(.error(["Unconfirmed"])), muted)
        XCTAssertEqual(try image(.muted), muted)
    }

    func testLiveAndMutedAccentsStayDistinctOnLightAndDarkBars() throws {
        for style in MenuBarStyle.allCases {
            for state in [Indicator.live, .muted] {
                var variants: [Data] = []
                for dark in [false, true] {
                    let image = state.statusImage(style: style, dark: dark)
                    let data = try XCTUnwrap(image.tiffRepresentation)
                    variants.append(data)
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
                    var accentPixels = 0
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                            guard color.alphaComponent > 0.8 else { continue }
                            let difference = color.greenComponent - color.redComponent
                            if state == .live ? difference > 0.25 : difference < -0.25 { accentPixels += 1 }
                        }
                    }
                    XCTAssertGreaterThan(accentPixels, 10, style.title)
                }
                XCTAssertNotEqual(variants.first, variants.last)
            }
        }
    }

    func testErrorBadgeShowsAPlainMicWithAYellowWarning() throws {
        for dark in [false, true] {
            let image = Indicator.error.statusImage(style: .badge, dark: dark)
            let data = try XCTUnwrap(image.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            func pixel(_ x: Int, _ y: Int) throws -> NSColor {
                try XCTUnwrap(bitmap.colorAt(x: x * bitmap.pixelsWide / 20,
                                             y: y * bitmap.pixelsHigh / 20)?.usingColorSpace(.sRGB))
            }
            // Solid across the mic capsule, with no Live waveform or Mute slash.
            for x in 5...9 { XCTAssertGreaterThan(try pixel(x, 5).alphaComponent, 0.9) }
            let badge = try pixel(17, 13)
            XCTAssertGreaterThan(badge.redComponent, badge.greenComponent)
            XCTAssertGreaterThan(badge.greenComponent - badge.blueComponent, 0.4)
        }
    }

    func testIconsWithBackgroundsUseWhiteForegrounds() throws {
        for style in [MenuBarStyle.rounded, .badge] {
            for state in Indicator.allCases {
                if style == .badge && (state == .idle || state == .disabled) { continue }
                for dark in [false, true] {
                    let image = state.statusImage(style: style, dark: dark)
                    // Isolate the mark inside the badge, excluding the main microphone.
                    let region = style == .badge ? NSRect(x: 12, y: 3.5, width: 6, height: 6)
                                                 : NSRect(origin: .zero, size: image.size)
                    // Render at 3× so thin strokes have solid pixels between antialiased edges.
                    let size = NSSize(width: region.width * 3, height: region.height * 3)
                    let scaled = NSImage(size: size, flipped: false) { bounds in
                        image.draw(in: bounds, from: region, operation: .sourceOver, fraction: 1)
                        return true
                    }
                    let data = try XCTUnwrap(scaled.tiffRepresentation)
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
                    let hasWhite = (0..<bitmap.pixelsHigh).contains { y in
                        (0..<bitmap.pixelsWide).contains { x in
                            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                            return color.alphaComponent > 0.9 &&
                                min(color.redComponent, color.greenComponent, color.blueComponent) > 0.9
                        }
                    }
                    XCTAssertTrue(hasWhite, "\(style.title) / \(state.rawValue) / dark: \(dark)")
                }
            }
        }
    }

    func testMenuSymbolsExistInAppKit() {
        for state in Indicator.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil), state.symbol)
        }
    }

    func testOutlinedMicChangesShapeWhenMuted() throws {
        let style = MenuBarStyle.outline
        XCTAssertEqual(style.size, NSSize(width: 20, height: 20))

        func hasInkAtCenter(_ state: Indicator) throws -> Bool {
            let data = try XCTUnwrap(state.statusImage(style: style, dark: true).tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            let center = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
            return center.alphaComponent > 0.5
        }

        XCTAssertFalse(try hasInkAtCenter(.live), "The live microphone capsule is hollow")
        XCTAssertTrue(try hasInkAtCenter(.muted), "The mute slash crosses the microphone capsule")
    }

    func testOutlinedLockHasClearSpaceOnBothSidesOfTheKeyhole() throws {
        for dark in [false, true] {
            let image = Indicator.blocked.statusImage(style: .outline, dark: dark)
            let data = try XCTUnwrap(image.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            // A line through the lock body crosses two edges and a separate keyhole.
            let y = bitmap.pixelsHigh * 13 / 20
            var strokes = 0
            var inStroke = false
            for x in 0..<bitmap.pixelsWide {
                let ink = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent > 0.5
                if ink && !inStroke { strokes += 1 }
                inStroke = ink
            }
            XCTAssertEqual(strokes, 3)
        }
    }

    func testEmptySelectionStartsIdleAndLooksDifferentFromLive() throws {
        let initial = Indicator(intent: .standby, observed: Snapshot().audio)
        XCTAssertEqual(initial, .idle)
        XCTAssertEqual(initial.symbol, "mic")
        XCTAssertNotEqual(try XCTUnwrap(initial.statusImage.tiffRepresentation),
                          try XCTUnwrap(Indicator.live.statusImage.tiffRepresentation))
        XCTAssertEqual(Indicator(intent: .live, observed: .idle), .idle)
        XCTAssertEqual(Indicator(intent: .muted, observed: .idle), .idle)
    }

    func testDistinctShapesAndHardwareConfirmation() {
        XCTAssertEqual(Set(Indicator.allCases.map(\.symbol)).count, Indicator.allCases.count)
        XCTAssertEqual(Indicator(intent: .live, observed: .live), .live)
        XCTAssertEqual(Indicator(intent: .standby, observed: .muted), .standby)
        XCTAssertEqual(Indicator(intent: .muted, observed: .muted), .muted)
        XCTAssertEqual(Indicator(intent: .blocked, observed: .muted), .blocked)
        XCTAssertEqual(Indicator(intent: .disabled, observed: .disabled), .disabled)
        XCTAssertEqual(Indicator(intent: .blocked, observed: .live), .error)
        XCTAssertEqual(Indicator(intent: .muted, observed: .error(["USB"])), .error)
        XCTAssertEqual(Indicator(intent: .live, observed: .muted), .error)
        XCTAssertEqual(Indicator(intent: .standby, observed: .noDevice), .noDevice)
    }
}
