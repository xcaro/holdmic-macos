// Keep names for disconnected inputs, but only match devices by their stable UID.
public struct Selection: Equatable {
    public private(set) var names: [String: String]

    public init(names: [String: String] = [:]) {
        self.names = names
    }

    public var uids: Set<String> { Set(names.keys) }

    public mutating func set(_ uid: String, controlled: Bool, in inventory: Inventory) {
        if controlled {
            guard let device = inventory.devices.first(where: { $0.uid == uid }),
                  device.supportsControl else { return }
            names[uid] = device.name
        } else {
            names[uid] = nil
        }
    }

    public func disconnected(in inventory: Inventory) -> [String] {
        uids.subtracting(inventory.devices.map(\.uid)).sorted()
    }
}
