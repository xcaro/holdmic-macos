import XCTest
import HoldMicCore
import CoreGraphics
import IOKit.hidsystem
@testable import HoldMicMac

final class TalkTests: XCTestCase {
    func testModeOrderAndSavedNames() {
        XCTAssertEqual(Mode.allCases.map(\.rawValue), ["Hybrid", "Push to Talk", "Push to Mute", "Toggle"])
    }

    func testHybridTapStaysLiveUntilNextTap() {
        var machine = TalkMachine(mode: .hybrid)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.down, now: 0)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 0.249, delay: 2)
        XCTAssertNil(machine.pressedAt)
        XCTAssertNil(machine.deadline)
        machine.handle(.timer, now: 121)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.down, now: 122)
        machine.handle(.up, now: 122.05, delay: 2)
        XCTAssertEqual(machine.target, .muted)
        XCTAssertNil(machine.deadline)
    }

    func testHybridHoldUsesReleaseDelayEvenWhenAlreadyLive() {
        var machine = TalkMachine(mode: .hybrid)
        machine.handle(.down, now: 0)
        machine.handle(.down, now: 0.2)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 0.25, delay: 0)
        XCTAssertEqual(machine.target, .muted)
        XCTAssertNil(machine.deadline)

        machine.handle(.open, now: 1)
        machine.handle(.down, now: 2)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 3, delay: 2)
        XCTAssertEqual(machine.deadline, 5)
        machine.handle(.timer, now: 4.99)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.timer, now: 5)
        XCTAssertEqual(machine.intent, .muted)
        XCTAssertNil(machine.deadline)
    }

    func testHybridRepressCancelsPendingMuteAndInterruptionMutesImmediately() {
        var machine = TalkMachine(mode: .hybrid)
        machine.handle(.down, now: 0)
        machine.handle(.up, now: 1, delay: 0.2)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.down, now: 1.1)
        XCTAssertNil(machine.deadline)
        machine.handle(.timer, now: 1.3)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 1.5, delay: 0.2)
        XCTAssertNotNil(machine.deadline)
        machine.handle(.interrupted, now: 1.6)
        XCTAssertEqual(machine.target, .muted)
        XCTAssertNil(machine.deadline)
    }

    func testHybridSoloGuardPreservesTapAndMeasuresHoldFromKeyDown() {
        var machine = TalkMachine(mode: .hybrid)
        machine.handle(.soloDown, now: 0)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.up, now: 0.05)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.soloDown, now: 1)
        machine.handle(.up, now: 1.05)
        XCTAssertEqual(machine.target, .muted)

        machine.handle(.soloDown, now: 2)
        machine.handle(.timer, now: 2.09)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.timer, now: 2.11)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 2.25, delay: 0.25)
        XCTAssertEqual(machine.target, .live)
        XCTAssertEqual(machine.deadline, 2.5)
        machine.handle(.timer, now: 2.5)
        XCTAssertEqual(machine.target, .muted)

        machine.handle(.soloDown, now: 3)
        machine.handle(.timer, now: 3.11)
        machine.handle(.up, now: 3.2)
        XCTAssertEqual(machine.target, .live)
    }

    func testCancelledHybridPressCannotLatchOnRelease() {
        for event in [TalkMachine.Event.interrupted, .mute, .configure(.hybrid)] {
            var machine = TalkMachine(mode: .hybrid)
            machine.handle(.down, now: 0)
            machine.handle(event, now: 0.05)
            machine.handle(.up, now: 0.1)
            XCTAssertEqual(machine.target, .muted)
            XCTAssertNil(machine.pressedAt)
        }
    }

    func testSoloPressGuardAndLateChordIgnoreReleaseDelay() {
        var machine = TalkMachine(mode: .pushToTalk)
        machine.handle(.soloDown, now: 0)
        machine.handle(.up, now: 0.04, delay: 2)
        machine.handle(.timer, now: 1)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.soloDown, now: 2)
        machine.handle(.timer, now: 2.09)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.timer, now: 2.11)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.interrupted, now: 2.2)
        machine.handle(.up, now: 2.3, delay: 2)
        XCTAssertEqual(machine.target, .muted)
        XCTAssertNil(machine.deadline)
        machine.handle(.soloDown, now: 3)
        machine.handle(.block, now: 3.01)
        machine.handle(.timer, now: 4)
        XCTAssertEqual(machine.intent, .blocked)
    }

    func testReleaseDelayRepressAndInterruption() {
        var machine = TalkMachine(mode: .pushToTalk)
        XCTAssertEqual(machine.intent, .standby)
        machine.handle(.down, now: 0)
        machine.handle(.up, now: 1, delay: 0.2)
        machine.handle(.timer, now: 1.1)
        XCTAssertEqual(machine.intent, .live)
        machine.handle(.down, now: 1.15)
        machine.handle(.timer, now: 1.3)
        XCTAssertEqual(machine.intent, .live)
        machine.handle(.up, now: 2, delay: 0.2)
        machine.handle(.timer, now: 2.21)
        XCTAssertEqual(machine.intent, .standby)
        machine.handle(.down, now: 3)
        machine.handle(.interrupted, now: 4)
        machine.handle(.up, now: 5)
        XCTAssertEqual(machine.intent, .muted)
    }

    func testPushToMuteAndMissingKeyUp() {
        var machine = TalkMachine(mode: .pushToMute)
        machine.handle(.open, now: 0)
        machine.handle(.down, now: 1)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.up, now: 2)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.down, now: 3)
        machine.handle(.interrupted, now: 3.5)
        machine.handle(.up, now: 4)
        XCTAssertEqual(machine.target, .muted)
    }

    func testToggleRepeatAndHardTimeout() {
        var machine = TalkMachine(mode: .toggle)
        machine.handle(.down, now: 0)
        machine.handle(.down, now: 1)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.up, now: 2)
        XCTAssertEqual(machine.target, .live)
        machine.handle(.down, now: 3)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.configure(.pushToTalk), now: 4)
        machine.handle(.down, now: 5)
        machine.handle(.timer, now: 125)
        XCTAssertEqual(machine.target, .muted)
    }

    func testBlockNeedsExplicitUnblockAndDisabledIgnoresKeys() {
        var machine = TalkMachine(mode: .pushToTalk)
        machine.handle(.down, now: 0)
        machine.handle(.block, now: 1)
        for event in [TalkMachine.Event.up, .down, .open, .disable, .enable, .configure(.toggle), .interrupted] {
            machine.handle(event, now: 2)
            XCTAssertEqual(machine.intent, .blocked)
        }
        machine.handle(.unblock, now: 3)
        XCTAssertEqual(machine.target, .muted)
        machine.handle(.disable, now: 4)
        machine.handle(.down, now: 5)
        XCTAssertEqual(machine.target, .restore)
        machine.handle(.enable, now: 6)
        XCTAssertEqual(machine.target, .muted)
    }

    func testSideSpecificOptionFnAndChord() {
        let option = Shortcut.rightOption
        let right = CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))
        XCTAssertEqual(option.edge(type: .flagsChanged, key: option.code, flags: right, repeated: false, held: false), .down)
        XCTAssertEqual(option.edge(type: .flagsChanged, key: option.code, flags: .maskAlternate, repeated: false, held: true), .up)
        XCTAssertTrue(Shortcut.function.isPressed(flags: .maskSecondaryFn))
        let chord = Shortcut(code: 49, flags: [.maskShift, .maskCommand], label: "⇧⌘Space")
        XCTAssertNil(chord.edge(type: .keyDown, key: 49, flags: .maskShift, repeated: false, held: false))
        XCTAssertNil(chord.edge(type: .keyDown, key: 49, flags: [.maskShift, .maskCommand], repeated: true, held: false))
        XCTAssertEqual(chord.edge(type: .keyDown, key: 49, flags: [.maskShift, .maskCommand], repeated: false, held: false), .down)
        XCTAssertNil(chord.edge(type: .flagsChanged, key: 58, flags: [.maskShift, .maskCommand, .maskAlternate], repeated: false, held: true))
        XCTAssertEqual(chord.edge(type: .flagsChanged, key: 56, flags: .maskCommand, repeated: false, held: true), .up)
    }
}
