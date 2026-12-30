import Carbon.HIToolbox
import CoreGraphics
import HoldMicCore
import IOKit.hidsystem
import XCTest
@testable import HoldMicMac

final class RightOptionTests: XCTestCase {
    private let option = Shortcut.rightOption

    func testOptionArrowCannotOpenAnyModeAndRequiresRelease() throws {
        for mode in Mode.allCases {
            let keys = GlobalKeys()
            keys.onlyWhenAlone = true
            keys.pollConflict = { _ in false }
            var machine = TalkMachine(mode: mode)
            keys.send = { [weak keys] edge in
                machine.handle(edge, now: 0, delay: 2)
                keys?.held = machine.pressedAt != nil
                XCTAssertEqual(machine.target, .muted)
            }
            let event = try XCTUnwrap(CGEvent(source: nil))
            func feed(_ type: CGEventType, _ key: Int, _ flags: CGEventFlags) {
                event.type = type
                event.setIntegerValueField(.keyboardEventKeycode, value: Int64(key))
                event.flags = flags
                keys.receive(type, event)
            }
            feed(.flagsChanged, kVK_RightOption, .maskAlternate)
            XCTAssertTrue(keys.held)
            feed(.keyDown, kVK_LeftArrow, .maskAlternate)
            feed(.keyUp, kVK_LeftArrow, .maskAlternate)
            keys.readOption = { .right }
            for _ in 0..<4 { keys.auditHeldKey() }
            XCTAssertFalse(keys.held)
            feed(.flagsChanged, kVK_RightOption, [])
            machine.handle(.timer, now: 1)
            XCTAssertEqual(machine.target, .muted)
            XCTAssertNil(machine.deadline)
            feed(.flagsChanged, kVK_RightOption, [.maskAlternate, .maskShift])
            XCTAssertFalse(keys.held)
        }
    }

    func testSoloGuardWithLimitedAccessCancelsBeforeReleaseAndRearms() {
        let keys = GlobalKeys()
        keys.onlyWhenAlone = true
        var machine = TalkMachine(mode: .toggle)
        keys.send = { [weak keys] edge in
            machine.handle(edge, now: 0)
            keys?.held = machine.pressedAt != nil
        }
        func sample(_ state: Shortcut.OptionState, conflict: Bool = false) {
            keys.readOption = { state }
            keys.pollConflict = { _ in conflict }
            keys.auditHeldKey()
            keys.auditHeldKey()
        }
        sample(.other)
        sample(.right)
        XCTAssertTrue(keys.held)
        sample(.right, conflict: true)
        sample(.right)
        sample(.other)
        XCTAssertEqual(machine.target, .muted)
        sample(.right)
        XCTAssertEqual(machine.target, .muted)
        sample(.other)
        XCTAssertEqual(machine.target, .live)
    }

    func testGenericOptionFlagUsesKeyCodeAndRejectsLeft() {
        let left = CGKeyCode(kVK_Option)
        let otherSide = CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))
        XCTAssertNil(option.edge(type: .flagsChanged, key: left, flags: .maskAlternate, repeated: false, held: false))
        XCTAssertNil(option.edge(type: .flagsChanged, key: option.code, flags: otherSide, repeated: false, held: false))
        XCTAssertEqual(option.edge(type: .flagsChanged, key: option.code, flags: .maskAlternate, repeated: false, held: false), .down)
        XCTAssertEqual(option.edge(type: .flagsChanged, key: option.code, flags: [], repeated: false, held: true), .up)
        XCTAssertEqual(option.edge(type: .keyDown, key: option.code, flags: [], repeated: false, held: false), .down)
        XCTAssertEqual(option.edge(type: .keyUp, key: option.code, flags: [], repeated: false, held: true), .up)
    }

    func testMissedPressRequiresReleaseAndRightSideEvidence() {
        var hold = OptionHold()
        let right = Shortcut.OptionState(flags: .maskAlternate, rightDown: true)
        let left = Shortcut.OptionState(flags: .maskAlternate, leftDown: true)
        let generic = Shortcut.OptionState(flags: .maskAlternate)
        XCTAssertEqual(right, .right)
        XCTAssertEqual(left, .other)
        XCTAssertEqual(generic, .unspecified)
        for state in [right, right, left, left, generic, generic, right] {
            XCTAssertNil(hold.update(state, held: false))
        }
        guard case .down? = hold.update(right, held: false) else { return XCTFail("Missing press") }
        for state in [right, right, left] { XCTAssertNil(hold.update(state, held: true)) }
        guard case .up? = hold.update(left, held: true) else { return XCTFail("Missing release") }
    }

    func testMissingKeyUpAfterEventForcesMute() {
        var hold = OptionHold()
        for state in [Shortcut.OptionState.right, .unspecified, .unspecified, .other] {
            XCTAssertNil(hold.update(state, held: true))
        }
        guard case .interrupted? = hold.update(.other, held: true) else { return XCTFail("Must mute immediately") }
    }

    func testPollingDrivesToggleAndPushToMuteWithoutAnEventTap() {
        for mode in [Mode.toggle, .pushToMute] {
            let keys = GlobalKeys()
            var machine = TalkMachine(mode: mode)
            keys.send = { [weak keys] edge in
                machine.handle(edge, now: 1, delay: 2)
                keys?.held = machine.pressedAt != nil
            }
            func sample(_ state: Shortcut.OptionState) {
                keys.readOption = { state }
                for _ in 0..<4 { keys.auditHeldKey() }
            }
            // A key held over startup, or an ambiguous Option, must not open audio.
            sample(.right)
            sample(.other)
            sample(.unspecified)
            XCTAssertFalse(keys.held)
            XCTAssertEqual(machine.target, .muted)
            sample(.right)
            XCTAssertTrue(keys.held)
            XCTAssertEqual(machine.target, mode == .toggle ? .live : .muted)
            sample(.other)
            XCTAssertFalse(keys.held)
            XCTAssertEqual(machine.target, .live)
            sample(.right)
            XCTAssertEqual(machine.target, .muted)
            sample(.other)
            XCTAssertEqual(machine.target, mode == .toggle ? .muted : .live)
            XCTAssertNil(machine.deadline)
        }
    }

    func testPushToMuteIgnoresLostReleaseAndRightOptionHeldAcrossRecording() throws {
        let keys = GlobalKeys()
        var machine = TalkMachine(mode: .pushToMute)
        keys.send = { [weak keys] edge in
            machine.handle(edge, now: 1)
            keys?.held = machine.pressedAt != nil
        }
        let event = try XCTUnwrap(CGEvent(source: nil))
        event.type = .flagsChanged
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_RightOption))
        event.flags = .maskAlternate
        keys.receive(.flagsChanged, event)
        XCTAssertTrue(keys.held)
        keys.readOption = { .other }
        keys.auditHeldKey()
        keys.auditHeldKey()
        XCTAssertFalse(keys.held)
        event.flags = []
        keys.receive(.flagsChanged, event)
        XCTAssertEqual(machine.target, .muted)

        keys.paused = true
        keys.auditHeldKey()
        keys.readOption = { .right }
        keys.paused = false
        keys.auditHeldKey()
        keys.auditHeldKey()
        XCTAssertFalse(keys.held)
        XCTAssertEqual(machine.target, .muted)
    }

    func testQuartzRightOptionThroughMachineToSelectedMics() throws {
        // Feed in-memory Quartz events directly. Nothing is posted globally.
        let keys = GlobalKeys()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let mute = Control(.mute)
        let io = FakeIO()
        io.values[1] = [mute: 0]
        io.values[3] = [mute: 0]
        let audio = try Silencer(io: io, recoveryFile: url)
        let inputs = Inventory(devices: [input(2), input(1), input(3)])
        var machine = TalkMachine(mode: .pushToTalk)
        var states = [audio.reconcile(inputs, selectedUIDs: ["uid1", "uid3"], target: machine.target)]
        keys.send = { [weak keys] edge in
            machine.handle(edge, now: 1, delay: 0)
            keys?.held = machine.pressedAt != nil
            states.append(audio.reconcile(inputs, selectedUIDs: ["uid1", "uid3"], target: machine.target))
        }
        let event = try XCTUnwrap(CGEvent(source: nil))
        event.type = .flagsChanged
        event.setIntegerValueField(.keyboardEventKeycode, value: Int64(kVK_RightOption))
        event.flags = .maskAlternate
        keys.receive(event.type, event)
        XCTAssertEqual(io.values[1]?[mute], 0)
        XCTAssertEqual(io.values[3]?[mute], 0)
        event.flags = []
        keys.receive(event.type, event)
        XCTAssertEqual(io.values[1]?[mute], 1)
        XCTAssertEqual(io.values[3]?[mute], 1)
        XCTAssertEqual(io.accessed, [1, 3])
        XCTAssertEqual(states, [.muted, .live, .muted])
    }
}
