public enum TerminationReason: String, Codable {
    case userQuit, userDisable, logout, shutdown, restart, updating, unexpected

    public var explicitRestore: Bool { self == .userQuit || self == .userDisable }
}

public enum ProtectionPolicy {
    public static func shouldRestore(_ reason: TerminationReason, blocked: Bool, recovering: Bool, privacy: Bool) -> Bool {
        if reason.explicitRestore { return true }
        if blocked || recovering || privacy { return false }
        return reason == .logout || reason == .shutdown || reason == .restart
    }

    public static func shouldRunWatchdog(privacy: Bool, enabled: Bool, selected: Set<String>) -> Bool {
        privacy && enabled && !selected.isEmpty
    }

    public static func interrupted(_ journal: Journal) -> Bool {
        journal.enabled && (journal.lifecycle == .active || journal.lifecycle == .recovering)
    }

    public static func canToggle(selected: Bool, available: Bool, intent: TalkMachine.Intent) -> Bool {
        selected ? intent != .blocked : available
    }
}
