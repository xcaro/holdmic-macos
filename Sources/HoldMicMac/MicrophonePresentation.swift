import Foundation
import HoldMicCore

/// Keep the menu icon and the HUD together while Core Audio processes a hotkey.
public struct MicrophonePresentation {
    public private(set) var indicator: Indicator = .idle
    public private(set) var feedback: MicrophoneFeedback?
    public private(set) var deadline: TimeInterval?
    private var target: Target = .restore

    public init() {}

    public mutating func update(machine: TalkMachine, snapshot: Snapshot, now: TimeInterval, current: Bool = true) {
        if !current { feedback = nil }
        let previous = target
        target = machine.target
        switch (previous, target) {
        case (.muted, .live), (.live, .muted):
            if indicator == .live || indicator == .muted || indicator == .standby {
                // On a quick reversal the old snapshot can appear to match
                // again. Wait for the queued result without extending the wait.
                if let deadline, now < deadline, snapshot.target == target { return }
                if deadline == nil { deadline = now + 0.060 }
            }
        default:
            if previous != target { deadline = nil }
        }

        if let deadline, now < deadline {
            switch (snapshot.target, snapshot.audio) {
            case (_, .error) where snapshot.awaitingReadback: return
            case (.muted, .muted) where target == .live: return
            case (.live, .live) where target == .muted:
                // A late open after a quick tap invalidates the muted icon.
                // Don't play a cue for the superseded request.
                if indicator != .live {
                    indicator = .live
                    feedback = nil
                }
                return
            default: break
            }
        }

        deadline = nil
        guard current else {
            indicator = snapshot.deviceStates.values.contains(.live) ? .live : .error
            return
        }
        indicator = target == .blocked && snapshot.target != .blocked
            ? .error : Indicator(intent: machine.intent, observed: snapshot.audio)
        feedback = MicrophoneFeedback(machine: machine, confirmedTarget: snapshot.target, audio: snapshot.audio)
    }
}
