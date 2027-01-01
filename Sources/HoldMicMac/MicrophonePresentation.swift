import Foundation
import HoldMicCore

/// Keep the menu icon and the HUD together while Core Audio processes a hotkey.
public struct MicrophonePresentation {
    public private(set) var indicator: Indicator = .idle
    // A pending request leaves the verified HUD in place, but cannot trigger a cue.
    public private(set) var hudFeedback: MicrophoneFeedback?
    public var feedback: MicrophoneFeedback? { deadline == nil ? hudFeedback : nil }
    public private(set) var deadline: TimeInterval?
    private var target: Target = .restore

    public init() {}

    public mutating func update(machine: TalkMachine, snapshot: Snapshot, now: TimeInterval, current: Bool = true) {
        let previous = target
        target = machine.target
        let reversing = previous != target && deadline != nil
        switch (previous, target) {
        case (.muted, .live), (.live, .muted):
            // A deselection can already have reported the new target and its
            // failure. Only wait for a transition the audio queue hasn't seen.
            if deadline == nil, snapshot.target != target,
               indicator == .live || indicator == .muted || indicator == .standby {
                deadline = now + 0.060
            }
        default:
            if previous != target { deadline = nil }
        }

        if let deadline, now < deadline {
            if !current && indicator != .live && snapshot.hasLiveInput {
                indicator = .live
                hudFeedback = nil
                return
            }
            // A quick reversal can make the old snapshot match again, even
            // on subsequent key events before the new result arrives.
            if snapshot.target == target && (reversing || !current) { return }
            switch (snapshot.target, snapshot.audio) {
            case (_, .error) where snapshot.awaitingReadback && (target == .live || indicator == .live): return
            case (.muted, .muted) where target == .live: return
            case (.live, .live) where target == .muted,
                 (.live, .mixed) where target == .muted:
                // A late open after a quick tap invalidates the muted icon.
                // Don't play a cue for the superseded request.
                if indicator != .live {
                    indicator = .live
                    hudFeedback = nil
                }
                return
            default: break
            }
        }

        deadline = nil
        guard current else {
            hudFeedback = nil
            indicator = snapshot.hasLiveInput ? .live : .error
            return
        }
        indicator = target == .blocked && snapshot.target != .blocked
            ? .error : Indicator(intent: machine.intent, observed: snapshot.audio)
        hudFeedback = MicrophoneFeedback(machine: machine, confirmedTarget: snapshot.target, audio: snapshot.audio)
    }
}
