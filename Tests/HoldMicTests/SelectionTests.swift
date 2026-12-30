import HoldMicCore
import XCTest

func input(_ object: UInt32, channels: UInt32 = 1, supportsControl: Bool = true) -> InputDevice {
    InputDevice(object: object, uid: "uid\(object)", name: "Mic \(object)", channels: channels,
                supportsControl: supportsControl)
}

final class SelectionTests: XCTestCase {
    func testDefaultAndVirtualMetadataNeverChangeControlSelection() {
        let virtual = InputDevice(object: 2, uid: "uid2", name: "Mic 2", channels: 2,
                                  supportsControl: true, isDefault: true, isVirtual: true)
        let current = Inventory(devices: [input(1), virtual])
        XCTAssertNotEqual(current, Inventory(devices: [input(1), input(2, channels: 2)]))
        var selection = Selection(names: ["uid1": "Mic 1"])
        XCTAssertTrue(selection.disconnected(in: current).isEmpty)
        XCTAssertEqual(selection.uids, ["uid1"])
        selection.set("uid2", controlled: true, in: current)
        XCTAssertEqual(selection.uids, ["uid1", "uid2"])
    }

    func testOnlyExplicitChoicesAreControlled() {
        let inventory = Inventory(devices: [input(3, supportsControl: false), input(1), input(2)])
        var selection = Selection()
        XCTAssertTrue(selection.uids.isEmpty)
        selection.set("uid3", controlled: true, in: inventory)
        selection.set("missing", controlled: true, in: inventory)
        XCTAssertTrue(selection.uids.isEmpty)
        selection.set("uid1", controlled: true, in: inventory)
        selection.set("uid2", controlled: true, in: inventory)
        XCTAssertEqual(selection.uids, ["uid1", "uid2"])
        selection.set("uid1", controlled: false, in: inventory)
        XCTAssertEqual(selection.names, ["uid2": "Mic 2"])
        selection.set("uid2", controlled: false, in: inventory)
        XCTAssertTrue(selection.uids.isEmpty)
    }

    func testRememberDisconnectedMicByUIDAndAllowRemovalWhileOffline() {
        var selection = Selection(names: ["uid1": "Mic 1", "uid2": "Mic 2"])
        let offline = Inventory(devices: [input(3), input(2)])
        XCTAssertEqual(selection.disconnected(in: offline), ["uid1"])
        let reconnected = InputDevice(object: 4, uid: "uid1", name: "Renamed", channels: 1, supportsControl: true)
        XCTAssertEqual(selection.disconnected(in: Inventory(devices: [reconnected, input(2)])), [])
        selection.set("uid1", controlled: false, in: offline)
        XCTAssertEqual(selection.uids, ["uid2"])
    }
}
