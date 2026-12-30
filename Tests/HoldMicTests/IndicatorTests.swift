import XCTest
import AppKit
import HoldMicCore
import HoldMicMac

final class IndicatorTests: XCTestCase {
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
        XCTAssertNil(sounds.next(cue(.live), enabled: true))
        machine.handle(.block, now: 1)
        let muted = try XCTUnwrap(sounds.next(cue(.muted), enabled: true))
        XCTAssertNotEqual(open.name, muted.name)
        machine.handle(.unblock, now: 2)
        XCTAssertNil(sounds.next(cue(.muted), enabled: true))
        machine.handle(.down, now: 3)
        XCTAssertNil(sounds.next(cue(.live), enabled: false))
    }

    func testFeedbackFollowsConfirmedHardwareThroughReleaseDelay() {
        var machine = TalkMachine(mode: .pushToTalk)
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

    func testFeedbackPersistsDuringPushToMuteAndHidesWhenDisabled() {
        var machine = TalkMachine(mode: .pushToMute)
        machine.handle(.down, now: 1)
        XCTAssertEqual(MicrophoneFeedback(machine: machine, confirmedTarget: .muted, audio: .muted)?.persistent, true)
        machine.handle(.up, now: 2)
        XCTAssertEqual(MicrophoneFeedback(machine: machine, confirmedTarget: .live, audio: .live)?.persistent, false)
        machine.handle(.disable, now: 3)
        XCTAssertNil(MicrophoneFeedback(machine: machine, confirmedTarget: .restore, audio: .disabled))
    }

    func testAllStatusImagesShareOneFrameAndRender() throws {
        let bounds = NSRect(x: 0, y: 0, width: 18, height: 18)
        for state in Indicator.allCases {
            let image = state.statusImage
            XCTAssertEqual(image.size, bounds.size, state.rawValue)
            XCTAssertEqual(image.alignmentRect, bounds, state.rawValue)
            XCTAssertEqual(image.isTemplate, state != .muted && state != .standby, state.rawValue)
            let data = try XCTUnwrap(image.tiffRepresentation)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
            let visible = (0..<bitmap.pixelsWide).contains { x in
                (0..<bitmap.pixelsHigh).contains { y in
                    (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5
                }
            }
            XCTAssertTrue(visible, state.rawValue)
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

    func testMutedBadgeRendersBothRedBackgroundAndWhiteGlyph() throws {
        let data = try XCTUnwrap(Indicator.muted.statusImage.tiffRepresentation)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        var red = 0
        var white = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                guard color.alphaComponent > 0.9 else { continue }
                if color.redComponent > 0.75 && color.greenComponent < 0.3 { red += 1 }
                if min(color.redComponent, color.greenComponent, color.blueComponent) > 0.8 { white += 1 }
            }
        }
        let pixels = bitmap.pixelsWide * bitmap.pixelsHigh
        XCTAssertGreaterThan(red, pixels / 3)
        XCTAssertGreaterThan(white, pixels / 20)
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
