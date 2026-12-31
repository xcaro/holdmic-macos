import Foundation
import HoldMicCore
import HoldMicAudio

public protocol AudioHardware: ControlIO {
    func inventory() -> Inventory
}
extension Hardware: AudioHardware {}

public protocol InventoryObserver {
    func watch(_ inventory: Inventory, selectedUIDs: Set<String>)
}
extension InputObserver: InventoryObserver {}

public protocol ShortcutSource: AnyObject {
    var shortcut: Shortcut { get set }
    var onlyWhenAlone: Bool { get set }
    var held: Bool { get set }
    var paused: Bool { get set }
    var send: (TalkMachine.Event) -> Void { get set }
    var sessionIssue: String? { get }
    var listening: Bool { get }
    var registered: Bool { get }
    func start(request: Bool)
    func stop()
    func auditHeldKey()
    func resetHold()
}
extension GlobalKeys: ShortcutSource {}
