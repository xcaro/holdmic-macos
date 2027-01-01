/// A cue must describe the result of the current request, including the
/// difference between ordinary mute and a newly requested block.
public struct MicrophoneFeedback: Equatable {
    public let state: Indicator
    public private(set) var persistent: Bool

    // The always-visible HUD can show an indicator even when there is no sound cue.
    public init(persistentHUD state: Indicator) {
        self.state = state
        persistent = true
    }

    public init?(machine: TalkMachine, confirmedTarget: Target, audio: AudioState) {
        guard machine.target == confirmedTarget else { return nil }
        switch Indicator(intent: machine.intent, observed: audio) {
        case .idle, .disabled: return nil
        case .standby, .muted:
            state = .muted
            persistent = machine.mode == .pushToMute && machine.pressedAt != nil
        case .live:
            state = .live
            persistent = machine.mode.talksWhileHeld && (machine.pressedAt != nil || machine.deadline != nil)
        case let status:
            state = status
            persistent = false
        }
    }

    public func forHUD(enabled: Bool, alwaysShowWhileLive: Bool) -> Self? {
        guard enabled else { return nil }
        guard alwaysShowWhileLive, state == .live else { return self }
        var result = self
        result.persistent = true
        return result
    }
}
