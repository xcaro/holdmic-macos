import AppKit
import HoldMicCore

public struct MicrophoneSounds {
    private var lastLive: Bool?

    public init() {}

    // Keep the last confirmed state across in-flight requests. Holding a key,
    // switching from muted to blocked, and enabling sounds are all silent.
    public mutating func next(_ feedback: MicrophoneFeedback?, enabled: Bool) -> NSSound? {
        let live: Bool
        switch feedback?.state {
        case .live: live = true
        case .muted, .blocked: live = false
        default: return nil
        }
        defer { lastLive = live }
        guard enabled, let previous = lastLive, previous != live else { return nil }
        return NSSound(named: live ? "Tink" : "Pop")
    }
}
