import Foundation

public enum Mode: String, CaseIterable, Codable {
    case pushToTalk = "Push to Talk"
    case pushToMute = "Push to Mute"
    case toggle = "Toggle"
}

public struct TalkMachine: Equatable {
    public enum Intent { case standby, live, muted, blocked, disabled }

    public private(set) var mode: Mode
    public private(set) var intent: Intent
    public private(set) var pressedAt: TimeInterval?
    public private(set) var deadline: TimeInterval?
    private var deferredPress = false
    public static let soloPressDelay: TimeInterval = 0.1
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
                guard pressedAt == nil else { return }
                pressedAt = now
                deadline = nil
                // Defer opening for a lone modifier. Muting is always immediate.
                if case .soloDown = event, mode != .pushToMute, intent != .live {
                    deferredPress = true
                    return
                }
                switch mode {
                case .pushToTalk: intent = .live
                case .pushToMute: intent = .muted
                case .toggle: intent = intent == .live ? .muted : .live
                }
            case .up:
                guard pressedAt != nil else { return }
                pressedAt = nil
                if deferredPress {
                    deferredPress = false
                    if mode == .toggle { intent = .live }
                    return
                }
                switch mode {
                case .pushToTalk:
                    if delay > 0 { deadline = now + min(delay, 2) }
                    else { intent = .standby }
                case .pushToMute: intent = .live
                case .toggle: break
                }
            case .timer:
                if let deadline, now >= deadline { reset() }
                if let pressedAt, now - pressedAt >= 120 { reset(to: .muted) }
                if deferredPress, mode == .pushToTalk, let pressedAt, now - pressedAt >= Self.soloPressDelay {
                    deferredPress = false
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
        deferredPress = false
        pressedAt = nil
        deadline = nil
        intent = next ?? (mode == .pushToTalk ? .standby : .muted)
    }
}
