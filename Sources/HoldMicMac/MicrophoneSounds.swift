import AppKit
import HoldMicCore

public enum MicrophoneSound: String, CaseIterable, Sendable {
    case basso = "Basso"
    case bottle = "Bottle"
    case morse = "Morse"
    case pop = "Pop"
    case purr = "Purr"
    case tink = "Tink"
    case none = "None"

    public static let defaultMute: Self = .basso
    public static let defaultUnmute: Self = .tink

    public var sound: NSSound? {
        self == .none ? nil : NSSound(named: rawValue)
    }
}

public struct MicrophoneSounds {
    private var lastLive: Bool?

    public init() {}

    // Keep the last confirmed state across in-flight requests. Holding a key,
    // switching from muted to blocked, and enabling sounds are all silent.
    public mutating func next(_ feedback: MicrophoneFeedback?, enabled: Bool,
                              muteSound: MicrophoneSound = .defaultMute,
                              unmuteSound: MicrophoneSound = .defaultUnmute) -> NSSound? {
        let live: Bool
        switch feedback?.state {
        case .live: live = true
        case .muted, .blocked: live = false
        default: return nil
        }
        defer { lastLive = live }
        guard enabled, let previous = lastLive, previous != live else { return nil }
        return (live ? unmuteSound : muteSound).sound
    }
}
