import HoldMicCore
import HoldMicMac
import XCTest

final class MenuBarMotionTests: XCTestCase {
    func testHoldToTalkStaysSteadyThroughReleaseDelay() {
        for mode in [Mode.pushToTalk, .hybrid] {
            var machine = TalkMachine(mode: mode)
            machine.handle(.down, now: 1)
            XCTAssertEqual(MenuBarMotion.defaultMotion.effective(for: .live, machine: machine, reduceMotion: false), .steady)
            machine.handle(.up, now: 2, delay: 0.15)
            XCTAssertNotNil(machine.deadline)
            XCTAssertEqual(MenuBarMotion.blink.effective(for: .live, machine: machine, reduceMotion: false), .steady)
        }
    }

    func testHybridTapAnimatesAfterRelease() {
        var machine = TalkMachine(mode: .hybrid)
        machine.handle(.down, now: 1)
        machine.handle(.up, now: 1.1, delay: 0.15)
        XCTAssertEqual(MenuBarMotion.defaultMotion.effective(for: .live, machine: machine, reduceMotion: false), .blink)
    }

    func testManualLiveAndHandsFreeModesAnimateAfterConfirmation() {
        for mode in Mode.allCases {
            var machine = TalkMachine(mode: mode)
            machine.handle(.open, now: 1)
            XCTAssertEqual(MenuBarMotion.blink.effective(for: .error, machine: machine, reduceMotion: false), .steady)
            XCTAssertEqual(MenuBarMotion.blink.effective(for: .live, machine: machine, reduceMotion: false), .blink)
            XCTAssertEqual(MenuBarMotion.blink.effective(for: .live, machine: machine, reduceMotion: true), .steady)
        }

        var toggle = TalkMachine(mode: .toggle)
        toggle.handle(.down, now: 1)
        XCTAssertEqual(MenuBarMotion.blink.effective(for: .live, machine: toggle, reduceMotion: false), .blink)

        var pushToMute = TalkMachine(mode: .pushToMute)
        pushToMute.handle(.down, now: 1)
        pushToMute.handle(.up, now: 2)
        XCTAssertEqual(MenuBarMotion.blink.effective(for: .live, machine: pushToMute, reduceMotion: false), .blink)
    }
}
