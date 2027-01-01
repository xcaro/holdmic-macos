import Foundation
import HoldMicCore

public enum MenuBarMotion: String, CaseIterable, Sendable {
    case steady, blink

    public static let defaultMotion = Self.blink
    public static let blinkOnFraction = 0.58

    public var title: String {
        switch self {
        case .steady: return "Steady"
        case .blink: return "Blink"
        }
    }

    public static let blinkPeriod: TimeInterval = 1

    public func effective(for indicator: Indicator, machine: TalkMachine, reduceMotion: Bool) -> Self {
        guard indicator == .live, machine.intent == .live, !reduceMotion else { return .steady }
        if machine.mode.talksWhileHeld && (machine.pressedAt != nil || machine.deadline != nil) {
            return .steady
        }
        return self
    }
}
