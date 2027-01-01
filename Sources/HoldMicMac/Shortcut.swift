import Carbon.HIToolbox
import CoreGraphics
import IOKit.hidsystem
import Foundation
import HoldMicCore

public struct Shortcut: Codable, Equatable, Sendable {
    public let code: CGKeyCode
    public let modifiers: UInt64
    public let label: String

    public static let rightOption = Shortcut(code: CGKeyCode(kVK_RightOption), flags: [], label: "Right Option ⌥")
    public static let function = Shortcut(code: CGKeyCode(kVK_Function), flags: [], label: "Fn / Globe")
    // Virtual key codes aren't in function-key order. Use the same table for
    // direct selection, recording (even without characters), and registration.
    public static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
    ].enumerated().map { Shortcut(code: CGKeyCode($0.element), flags: [], label: "F\($0.offset + 1)") }
    static let mask: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]

    public init(code: CGKeyCode, flags: CGEventFlags, label: String) {
        self.code = code
        self.modifiers = flags.intersection(Self.mask).rawValue
        self.label = label
    }

    var standalone: Bool { code == Self.rightOption.code || code == Self.function.code }
    public var canPoll: Bool { code == Self.rightOption.code }
    var isFunctionKey: Bool { Self.functionKeys.contains { $0.code == code } }

    enum OptionState {
        case right, other, unspecified

        init(flags: CGEventFlags, rightDown: Bool = false, leftDown: Bool = false) {
            if flags.rawValue & UInt64(NX_DEVICERALTKEYMASK) != 0 || rightDown {
                self = .right
            } else if flags.rawValue & UInt64(NX_DEVICELALTKEYMASK) != 0 || leftDown || !flags.contains(.maskAlternate) {
                self = .other
            } else {
                self = .unspecified
            }
        }

        static func current() -> Self {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            return Self(flags: flags,
                        rightDown: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_RightOption)),
                        leftDown: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Option)))
        }
    }

    func isPressed(flags: CGEventFlags) -> Bool {
        if code == Self.function.code { return flags.contains(.maskSecondaryFn) }
        if code == Self.rightOption.code { return OptionState(flags: flags) == .right }
        return flags.intersection(Self.mask).rawValue == modifiers
    }

    var physicallyHeld: Bool {
        if code == Self.rightOption.code { return OptionState.current() != .other }
        let flags = CGEventSource.flagsState(.combinedSessionState)
        if standalone { return isPressed(flags: flags) }
        return flags.rawValue & modifiers == modifiers && CGEventSource.keyState(.combinedSessionState, key: code)
    }

    enum Edge { case down, up }

    func edge(type: CGEventType, key: CGKeyCode, flags: CGEventFlags, repeated: Bool, held: Bool) -> Edge? {
        if standalone {
            guard key == code else { return nil }
            if type == .keyDown { return held || repeated ? nil : .down }
            if type == .keyUp { return held ? .up : nil }
            guard type == .flagsChanged else { return nil }
            if code == Self.rightOption.code && OptionState(flags: flags) == .unspecified {
                // The event key code identifies the side even when Quartz
                // provides only the device-independent Option flag.
                return held ? .up : .down
            }
            let pressed = isPressed(flags: flags)
            return pressed == held ? nil : (pressed ? .down : .up)
        }
        if type == .flagsChanged && held && flags.rawValue & modifiers != modifiers { return .up }
        guard key == code else { return nil }
        if type == .keyUp && held { return .up }
        if type == .keyDown && !held && !repeated && isPressed(flags: flags) { return .down }
        return nil
    }
}

// Recover a missed Right Option press in any mode. A held key
// across launch, lock, manual mute or reconfiguration must not reopen audio.
struct OptionHold {
    private var armed = false
    private var downSamples = 0
    private var upSamples = 0
    private var sampledPress = false

    mutating func update(_ state: Shortcut.OptionState, held: Bool) -> TalkMachine.Event? {
        if held {
            armed = false
            downSamples = 0
            upSamples = state == .other ? upSamples + 1 : 0
            guard upSamples >= 2 else { return nil }
            let event: TalkMachine.Event = sampledPress ? .up : .interrupted
            self = OptionHold()
            armed = true
            return event
        }
        upSamples = 0
        sampledPress = false
        if state == .other { armed = true }
        downSamples = armed && state == .right ? downSamples + 1 : 0
        guard downSamples >= 2 else { return nil }
        armed = false
        sampledPress = true
        return .down
    }
}
