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
        // A group with at least one unmuted mic still shows Unmuted.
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

    func testLiveUsesRedInEveryStyleAndMutedOnlyInRoundedAndBadge() throws {
        for style in MenuBarStyle.allCases {
            for dark in [false, true] {
                let live = try bitmap(.live, style: style, dark: dark)
                let muted = try bitmap(.muted, style: style, dark: dark)
                func redPixels(in image: NSBitmapImageRep) -> Int {
                    var count = 0
                    for y in 0..<image.pixelsHigh {
                        for x in 0..<image.pixelsWide {
                            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                                  color.alphaComponent > 0.8 else { continue }
                            if color.redComponent - color.greenComponent > 0.25,
                               color.redComponent - color.blueComponent > 0.25 {
                                count += 1
                            }
                        }
                    }
                    return count
                }
                XCTAssertGreaterThan(redPixels(in: live), 10, style.title)
                if style == .rounded || style == .badge {
                    XCTAssertGreaterThan(redPixels(in: muted), 10, style.title)
                } else {
                    XCTAssertEqual(redPixels(in: muted), 0, style.title)
                }
            }
        }
    }

    func testUnderlineHasAContinuousBarInEveryState() throws {
        for state in Indicator.allCases {
            for dark in [false, true] {
                let image = try bitmap(state, style: .underline, dark: dark)
                // Look below the glyph. A full-width run is the underline, even when faint.
                let foundBar = (image.pixelsHigh * 5 / 6..<image.pixelsHigh).contains { y in
                    (image.pixelsWide / 4..<image.pixelsWide * 3 / 4).allSatisfy { x in
                        (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2
                    }
                }
                XCTAssertTrue(foundBar, state.rawValue)
            }
        }
    }

    func testWarningBadgesUseAPlainMicAndSeparateMarks() throws {
        for dark in [false, true] {
            let blocked = try bitmap(.blocked, style: .badge, dark: dark)
            let error = try bitmap(.error, style: .badge, dark: dark)
            let missing = try bitmap(.noDevice, style: .badge, dark: dark)
            let disabled = try bitmap(.disabled, style: .badge, dark: dark)
            // The mic capsule has enough room for a waveform or warning mark.
            // For Badge it stays solid for these three states and hollow for Disabled.
            func capsuleAlpha(_ image: NSBitmapImageRep) throws -> CGFloat {
                let pixel = try XCTUnwrap(image.colorAt(x: image.pixelsWide * 8 / 20,
                                                       y: image.pixelsHigh * 6 / 20))
                return pixel.alphaComponent
            }
            for image in [blocked, error, missing] {
                XCTAssertGreaterThan(try capsuleAlpha(image), 0.6)
            }
            XCTAssertLessThan(try capsuleAlpha(disabled), 0.15)

            // A region inside the badge stays distinct even without the mic silhouette.
            func badgeRegion(_ image: NSBitmapImageRep) -> [NSColor?] {
                let columns = image.pixelsWide * 12 / 20..<image.pixelsWide * 17 / 20
                let rows = image.pixelsHigh * 12 / 20..<image.pixelsHigh * 18 / 20
                return rows.flatMap { y in columns.map { x in image.colorAt(x: x, y: y) } }
            }
            XCTAssertNotEqual(badgeRegion(blocked), badgeRegion(error))
            XCTAssertNotEqual(badgeRegion(error), badgeRegion(missing))
            XCTAssertNotEqual(badgeRegion(missing), badgeRegion(disabled))
        }
    }

    func testErrorAndNoMicCutTheirMarksIntoTheMicCapsule() throws {
        for state in [Indicator.error, .noDevice] {
            let image = try bitmap(state, style: .cornerDot, dark: false)
            func alpha(_ x: Double, _ y: Double) throws -> CGFloat {
                let color = try XCTUnwrap(image.colorAt(x: Int(Double(image.pixelsWide) * x / 20),
                                                        y: Int(Double(image.pixelsHigh) * y / 20)))
                return color.alphaComponent
            }
            // Both marks end in a small dot inside the mic. Compare it with
            // the painted capsule on either side of the dot.
            XCTAssertLessThan(try alpha(8.55, 10.15), 0.3, state.rawValue)
            XCTAssertGreaterThan(try alpha(6.5, 10.15), 0.6, state.rawValue)
            XCTAssertGreaterThan(try alpha(10.6, 10.15), 0.6, state.rawValue)
        }
    }

    func testLiveBlinkChangesEveryStyleWhileOtherStatesStaySteady() throws {
        for style in MenuBarStyle.allCases {
            for dark in [false, true] {
                func frame(_ state: Indicator, _ motion: MenuBarMotion, _ phase: Double) throws -> Data {
                    try XCTUnwrap(state.statusImage(style: style, dark: dark,
                                                    motion: motion, phase: phase).tiffRepresentation)
                }
                XCTAssertNotEqual(try frame(.live, .blink, 0), try frame(.live, .blink, 0.75), style.title)
                XCTAssertEqual(try frame(.live, .steady, 0), try frame(.live, .steady, 0.75), style.title)
                XCTAssertEqual(try frame(.muted, .blink, 0), try frame(.muted, .blink, 0.75), style.title)
            }
        }
    }

    func testLiveBlinkAlternatesRedBetweenBackgroundAndSymbol() throws {
        for style in [MenuBarStyle.rounded, .badge] {
            // Sample the solid fill and the center of the symbol, clear of antialiased edges.
            let fill = style == .rounded ? CGPoint(x: 4, y: 10) : CGPoint(x: 13, y: 12)
            let mark = style == .rounded ? CGPoint(x: 13, y: 10) : CGPoint(x: 15, y: 14)
            func color(_ image: NSBitmapImageRep, at point: CGPoint) throws -> NSColor {
                let x = Int(point.x * CGFloat(image.pixelsWide) / style.size.width)
                let y = Int(point.y * CGFloat(image.pixelsHigh) / style.size.height)
                return try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            }
            for symbol in MenuBarSymbol.allCases {
                for dark in [false, true] {
                    func render(_ phase: Double) throws -> NSBitmapImageRep {
                        let image = Indicator.live.statusImage(style: style, dark: dark, symbol: symbol,
                                                               motion: .blink, phase: phase, scale: 4)
                        return try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
                    }
                    let on = try render(0)
                    let off = try render(MenuBarMotion.blinkOnFraction)
                    let red = try color(on, at: fill)
                    XCTAssertEqual(red.alphaComponent, 1)
                    XCTAssertGreaterThan(red.redComponent - red.greenComponent, 0.5)
                    XCTAssertEqual(try color(on, at: mark).alphaComponent, 0, "\(style.title) / \(symbol.title)")
                    XCTAssertEqual(try color(off, at: mark), red, "\(style.title) / \(symbol.title)")
                    XCTAssertEqual(try color(off, at: fill).alphaComponent, 0, "\(style.title) / \(symbol.title)")
                    if style == .badge {
                        let mainSymbol = CGPoint(x: 8, y: 10)
                        XCTAssertEqual(try color(on, at: mainSymbol), try color(off, at: mainSymbol))
                    }
                }
            }
        }
    }

    func testWaveformAndMicrophoneAreDistinctForLiveAndMuted() throws {
        for style in MenuBarStyle.allCases {
            for state in [Indicator.live, .muted] {
                let mic = state.statusImage(style: style, dark: true, symbol: .microphone)
                let wave = state.statusImage(style: style, dark: true, symbol: .waveform)
                XCTAssertEqual(mic.size, wave.size, style.title)
                XCTAssertNotEqual(try XCTUnwrap(mic.tiffRepresentation),
                                  try XCTUnwrap(wave.tiffRepresentation), style.title)
            }
        }
    }

    private func bitmap(_ state: Indicator, style: MenuBarStyle, dark: Bool) throws -> NSBitmapImageRep {
        let image = state.statusImage(style: style, dark: dark)
        // Keep thin strokes distinguishable from their antialiased edges.
        let size = NSSize(width: image.size.width * 3, height: image.size.height * 3)
        let scaled = NSImage(size: size, flipped: false) { bounds in
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        return try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(scaled.tiffRepresentation)))
    }

    func testMenuSymbolsExistInAppKit() {
        for state in Indicator.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: state.symbol, accessibilityDescription: nil), state.symbol)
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
