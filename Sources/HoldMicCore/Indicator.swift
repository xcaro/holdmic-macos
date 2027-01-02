public enum Indicator: String, CaseIterable {
    case idle = "Idle"
    case live = "Unmuted"
    case standby = "Standby"
    case muted = "Muted"
    case blocked = "Blocked"
    case disabled = "Disabled"
    case error = "Error"
    case noDevice = "No active microphones"

    public var symbol: String {
        switch self {
        case .idle: return "mic"
        case .live: return "mic.fill"
        case .standby: return "hand.raised.fill"
        case .muted: return "mic.slash.fill"
        case .blocked: return "lock.fill"
        case .disabled: return "pause.circle"
        case .error: return "exclamationmark.circle.fill"
        case .noDevice: return "questionmark.circle"
        }
    }

    public init(intent: TalkMachine.Intent, observed: AudioState) {
        switch (intent, observed) {
        case (_, .idle): self = .idle
        case (_, .noDevice): self = .noDevice
        case (.disabled, .disabled): self = .disabled
        case (.live, .live), (.live, .mixed): self = .live
        case (.blocked, .muted): self = .blocked
        case (.muted, .muted): self = .muted
        case (.standby, .muted): self = .standby
        default: self = .error
        }
    }
}
