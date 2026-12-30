import Carbon.HIToolbox
import CoreGraphics
import HoldMicCore
import XCTest
@testable import HoldMicMac

final class FunctionKeyTests: XCTestCase {
    func testFunctionKeySelectionAndModifiers() throws {
        let keys = Shortcut.functionKeys
        XCTAssertEqual(keys.map(\.label), (1...20).map { "F\($0)" })
        XCTAssertEqual(Set(keys.map(\.code)).count, 20)
        XCTAssertEqual(keys[4].code, CGKeyCode(kVK_F5))
        XCTAssertEqual(keys[4].carbonModifiers, 0)
        XCTAssertFalse(Shortcut.function.isFunctionKey)
        XCTAssertFalse(Shortcut.rightOption.isFunctionKey)
        XCTAssertFalse(Shortcut(code: CGKeyCode(kVK_Mute), flags: [], label: "Mute").isFunctionKey)
        let chord = Shortcut(code: CGKeyCode(kVK_F5), flags: [.maskShift, .maskCommand, .maskSecondaryFn], label: "⇧⌘F5")
        XCTAssertTrue(chord.isFunctionKey)
        XCTAssertEqual(chord.carbonModifiers, UInt32(shiftKey | cmdKey))
        let data = try JSONEncoder().encode(chord)
        XCTAssertEqual(try JSONDecoder().decode(Shortcut.self, from: data), chord)
    }

    func testF5WithAndWithoutFnThroughQuartz() throws {
        let keys = GlobalKeys()
        keys.shortcut = Shortcut.functionKeys[4]
        var machine = TalkMachine(mode: .toggle)
        keys.send = { [weak keys] event in
            machine.handle(event, now: 1)
            keys?.held = machine.pressedAt != nil
        }
        let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_F5), keyDown: true))
        event.flags = .maskControl
        keys.receive(.keyDown, event)
        XCTAssertFalse(keys.held)
        event.flags = .maskSecondaryFn
        keys.receive(.keyDown, event)
        XCTAssertTrue(keys.held)
        XCTAssertEqual(machine.target, .live)
        event.flags = []
        keys.receive(.keyUp, event)
        XCTAssertEqual(machine.target, .live)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        keys.receive(.keyDown, event)
        XCTAssertFalse(keys.held)
        event.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        keys.receive(.keyDown, event)
        keys.receive(.keyUp, event)
        XCTAssertEqual(machine.target, .muted)
    }

    func testRegisteredKeyEdgesDriveAllModesAndIgnoreStaleReleases() {
        for mode in Mode.allCases {
            let keys = GlobalKeys()
            keys.shortcut = Shortcut.functionKeys[4]
            var machine = TalkMachine(mode: mode)
            keys.send = { [weak keys] event in
                machine.handle(event, now: 1)
                keys?.held = machine.pressedAt != nil
            }
            keys.paused = true
            keys.receive(.down)
            keys.paused = false
            keys.receive(.up)
            XCTAssertEqual(machine.target, .muted)
            keys.receive(.down)
            keys.receive(.down)
            XCTAssertEqual(machine.target, mode == .pushToMute ? .muted : .live)
            keys.receive(.up)
            XCTAssertEqual(machine.target, mode == .pushToTalk ? .muted : .live)
            keys.receive(.down)
            keys.send(.interrupted)
            keys.receive(.up)
            XCTAssertEqual(machine.target, .muted)
            XCTAssertFalse(keys.held)
        }
    }
}
