import HoldMicCore

func mic(_ uid: String = "a", object: UInt32 = 1, channels: UInt32 = 1, primary: Bool = false) -> InputDevice {
    InputDevice(object: object, uid: uid, name: uid.uppercased(), channels: channels,
                supportsControl: true, isDefault: primary)
}

let a = mic()
let b = mic("b", object: 2)
let both = Inventory(devices: [a, b])
let one = Inventory(devices: [a])
let empty = Inventory(devices: [])

import HoldMicMac

extension FakeControlIO: AudioHardware {
    func inventory() -> Inventory {
        beforeInventory?()
        return inputs
    }
}

final class FakeInventory: InventoryObserver {
    var watched: Set<String> = []
    var onWatch: (() -> Void)?
    func watch(_ inventory: Inventory, selectedUIDs: Set<String>) {
        watched = selectedUIDs
        onWatch?()
    }
}
