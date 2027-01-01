public struct InputDevice: Equatable, Identifiable, Sendable {
    public var id: String { uid }
    public let object: UInt32
    public let uid: String
    public let name: String
    public let channels: UInt32
    public let supportsControl: Bool
    public let isDefault: Bool
    public let isVirtual: Bool

    public init(object: UInt32, uid: String, name: String, channels: UInt32, supportsControl: Bool,
                isDefault: Bool = false, isVirtual: Bool = false) {
        self.object = object
        self.uid = uid
        self.name = name
        self.channels = channels
        self.supportsControl = supportsControl
        self.isDefault = isDefault
        self.isVirtual = isVirtual
    }
}

public struct Inventory: Equatable, Sendable {
    public let devices: [InputDevice]
    public let issues: [String]

    public init(devices: [InputDevice], issues: [String] = []) {
        self.devices = devices
        self.issues = issues
    }
}
