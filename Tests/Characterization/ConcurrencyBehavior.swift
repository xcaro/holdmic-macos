import AppKit
import HoldMicCore
import os
@testable import HoldMicMac

@MainActor
func concurrencyBehavior() {
    test("Watchdog handshakes stay off main and reports preserve session order") { f in
        try f.prepareSession()
        let id = UUID()
        var reports = [WatchdogStatus]()
        var onMain = true
        var disarmedOnMain = true
        f.helper.onDisarm = { disarmedOnMain = Thread.isMainThread }
        f.watchdog.observe { session, status in
            onMain = onMain && Thread.isMainThread && session == (status == .off ? nil : id)
            reports.append(status)
        }
        f.watchdog.protect(id)
        f.watchdog.synchronize()
        f.watchdog.disarm()
        try check(f.helper.disarms == 1 && !disarmedOnMain)
        f.flush()
        try check(onMain && reports == [.starting, .armed, .off])
    }

    test("Main timer expires a release without another key event") { f in
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        f.keys.canListen = false
        try f.prepareSession()
        let session = try SessionCoordinator(folder: f.folder, defaults: f.defaults, session: f.audio,
                                             keys: f.keys, clock: f.clock.read, automatic: true, watchdog: f.watchdog)
        defer { session.stop(reason: .unexpected) }
        f.flush()
        f.keys.send(.down)
        f.keys.send(.up)
        f.flush()
        try check(session.snapshot.audio == .live && session.machine.deadline != nil)
        session.changed = { [weak session] in
            if session?.machine.deadline == nil { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        f.clock.advance(session.delay)
        let timeout = Date(timeIntervalSinceNow: 2)
        while session.machine.deadline != nil && Date() < timeout {
            _ = RunLoop.main.run(mode: .default, before: timeout)
        }
        session.changed = {}
        f.flush()
        try check(session.machine.deadline == nil && session.snapshot.audio == .muted)
    }

    test("A workspace interruption updates state on main before posting returns") { _ in
        let center = NotificationCenter()
        let monitor = SystemEventMonitor(center: center)
        let events = OSAllocatedUnfairLock(initialState: [String]())
        monitor.interrupted = { [weak monitor] in
            if Thread.isMainThread, monitor?.sessionIssue == "Session inactive or display asleep" {
                events.withLock { $0.append("interrupted") }
            }
        }
        DispatchQueue.global().async {
            center.post(name: NSWorkspace.willSleepNotification, object: nil)
            events.withLock { $0.append("returned") }
            DispatchQueue.main.async { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        let timeout = Date(timeIntervalSinceNow: 2)
        while !events.withLock({ $0.contains("returned") }) && Date() < timeout {
            _ = RunLoop.main.run(mode: .default, before: timeout)
        }
        try check(events.withLock { $0 } == ["interrupted", "returned"])
    }
}
