public enum ProtectionPolicy {
    public static func enabled(recovering: Bool, disabled: Bool) -> Bool {
        !recovering && !disabled
    }

    public static func canToggle(selected: Bool, available: Bool, intent: TalkMachine.Intent) -> Bool {
        selected ? intent != .blocked : available
    }
}
