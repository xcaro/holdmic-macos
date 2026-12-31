import Foundation

public enum Mode: String, CaseIterable, Codable {
    case hybrid = "Hybrid"
    case pushToTalk = "Push to Talk"
    case pushToMute = "Push to Mute"
    case toggle = "Toggle"

    public var talksWhileHeld: Bool { self == .pushToTalk || self == .hybrid }
}

public struct TalkMachine: Equatable {
    public enum Intent { case standby, live, muted, blocked, disabled }

    private struct Press: Equatable {
        let startedAt: TimeInterval
        let startedLive: Bool
        var deferred = false
    }

    public private(set) var mode: Mode
    public private(set) var intent: Intent
    private var press: Press?
    public var pressedAt: TimeInterval? { press?.startedAt }
    public private(set) var deadline: TimeInterval?
    public static let soloPressDelay: TimeInterval = 0.1
    public static let hybridHoldThreshold: TimeInterval = 0.25

    public var target: Target {
        switch intent {
        case .live: return .live
        case .blocked: return .blocked
        case .disabled: return .restore
        default: return .muted
        }
    }

    public init(mode: Mode, enabled: Bool = true, blocked: Bool = false) {
        self.mode = mode
        intent = blocked ? .blocked : (!enabled ? .disabled : (mode == .pushToTalk ? .standby : .muted))
    }

    public enum Event {
        case down, soloDown, up, timer, interrupted
        case mute, open, block, unblock, disable, enable, configure(Mode)
    }

    public mutating func handle(_ event: Event, now: TimeInterval, delay: TimeInterval = 0) {
        switch event {
        case .configure(let newMode):
            mode = newMode
            if intent != .disabled && intent != .blocked { reset() }
        case .unblock:
            if intent == .blocked { reset() }
        case .enable:
            if intent == .disabled { reset() }
        default:
            guard intent != .blocked && intent != .disabled else { return }
            switch event {
            case .down, .soloDown:
                guard press == nil else { return }
                press = Press(startedAt: now, startedLive: intent == .live)
                deadline = nil
                // Give a lone modifier time to become part of another shortcut.
                if case .soloDown = event, mode != .pushToMute, intent != .live {
                    press?.deferred = true
                    return
                }
                switch mode {
                case .hybrid, .pushToTalk: intent = .live
                case .pushToMute: intent = .muted
                case .toggle: intent = intent == .live ? .muted : .live
                }
            case .up:
                guard let press else { return }
                self.press = nil
                switch mode {
                case .hybrid where now - press.startedAt < Self.hybridHoldThreshold:
                    // Taps toggle immediately, even with a release delay configured.
                    intent = press.startedLive ? .muted : .live
                case .hybrid, .pushToTalk:
                    guard !press.deferred else { return }
                    if delay > 0 { deadline = now + min(delay, 2) }
                    else { reset() }
                case .pushToMute: intent = .live
                case .toggle:
                    if press.deferred { intent = .live }
                }
            case .timer:
                if let deadline, now >= deadline { reset() }
                guard let press else { return }
                let duration = now - press.startedAt
                if duration >= 120 {
                    reset(to: .muted)
                } else if press.deferred, mode.talksWhileHeld, duration >= Self.soloPressDelay {
                    self.press?.deferred = false
                    intent = .live
                }
            case .interrupted, .mute: reset(to: .muted)
            case .open: reset(to: .live)
            case .block: reset(to: .blocked)
            case .disable: reset(to: .disabled)
            default: break
            }
        }
    }

    private mutating func reset(to next: Intent? = nil) {
        press = nil
        deadline = nil
        intent = next ?? (mode == .pushToTalk ? .standby : .muted)
    }
}
