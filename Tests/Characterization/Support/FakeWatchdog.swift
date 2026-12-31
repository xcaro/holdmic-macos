import Foundation
@testable import HoldMicMac

final class FakeWatchdog: WatchdogChild {
    var running = false
    var launches: [UUID] = []
    var disarms = 0
    var fail = false
    var onDisarm: () -> Void = {}
    func launch(_ session: UUID) throws -> WatchdogChild {
        launches.append(session)
        if fail { throw Failure("spawn failed") }
        return self
    }
    func arm() throws { running = true }
    func disarm() -> Bool {
        onDisarm()
        disarms += 1
        running = false
        return true
    }
}
