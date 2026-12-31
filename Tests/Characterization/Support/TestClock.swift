import Foundation

final class TestClock {
    var now: TimeInterval = 10
    func read() -> TimeInterval { now }
    func advance(_ interval: TimeInterval) { now += interval }
}
