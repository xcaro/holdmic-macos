import HoldMicCore
import HoldMicMac

final class FakeSystemEvents: ShortcutSource {
    var shortcut = Shortcut.rightOption
    var onlyWhenAlone = false
    var held = false
    var paused = false
    var send: (TalkMachine.Event) -> Void = { _ in }
    var sessionIssue: String?
    var canListen = true
    var listening = false
    var registered = false
    func start(request: Bool) { listening = canListen }
    func stop() { listening = false }
    func auditHeldKey() {}
    func resetHold() {}
    func interrupt(_ issue: String) {
        sessionIssue = issue
        send(.interrupted)
    }
}
