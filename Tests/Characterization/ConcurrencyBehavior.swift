import AppKit
import HoldMicCore
import os
@testable import HoldMicMac

private final class Listener: InventoryObserver {
    let removed: () -> Void
    init(removed: @escaping () -> Void) { self.removed = removed }
    func watch(_ inventory: Inventory, selectedUIDs: Set<String>) {}
    deinit { removed() }
}

@MainActor
func concurrencyBehavior() {
    for stop in [true, false] {
        test("Audio releases the inventory listener off main, explicit stop = \(stop)") { f in
            let removed = DispatchSemaphore(value: 0)
            let onMain = OSAllocatedUnfairLock(initialState: true)
            var audio: AudioSession? = try AudioSession(
                folder: f.folder, defaults: f.defaults, hardware: f.io, observe: { queue, _ in
                    Listener {
                        dispatchPrecondition(condition: .onQueue(queue))
                        onMain.withLock { $0 = Thread.isMainThread }
                        removed.signal()
                    }
                }, automatic: false)
            audio?.start(target: .restore) { _ in }
            audio?.synchronize()
            if stop { audio?.stop(reason: .unexpected) }
            audio = nil
            try check(removed.wait(timeout: .now() + 2) == .success && !onMain.withLock { $0 })
        }
    }

    test("Audio startup returns the journal error before observing or writing devices") { f in
        let broken = Data("{invalid".utf8)
        try broken.write(to: f.file)
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        do {
            try f.prepareSession()
            throw Failure("Audio session accepted an invalid journal")
        } catch JournalError.load {}
        try check(f.io.writes.isEmpty && f.observer.watched.isEmpty)
        try check(try Data(contentsOf: f.file) == broken)
    }

    test("Inventory changes posted during registration trigger an audio audit") { f in
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        let audio = try AudioSession(folder: f.folder, defaults: f.defaults, hardware: f.io, observe: { _, changed in
            f.observer.onWatch = { [weak observer = f.observer, io = f.io] in
                observer?.onWatch = nil
                io.inputs = empty
                changed()
                changed()
            }
            return f.observer
        }, automatic: false)
        defer { audio.stop(reason: .unexpected) }
        var states = [AudioState]()
        audio.start(target: .muted) { snapshot in
            states.append(snapshot.audio)
            if states.count == 2 { CFRunLoopStop(CFRunLoopGetMain()) }
        }
        let timeout = Date(timeIntervalSinceNow: 2)
        while states.count < 2 && Date() < timeout {
            _ = RunLoop.main.run(mode: .default, before: timeout)
        }
        try check(states == [.muted, .noDevice])
    }

    test("The first audio command observes inventory even before snapshot delivery starts") { f in
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        try f.prepareSession()
        f.audio.set(.muted)
        f.audio.synchronize()
        try check(f.observer.watched == ["a"] && f.io.levels["a"]?[mute] == 1)
    }

    test("Deselect and stop wait for the audio queue without running HAL on main") { f in
        let model = try f.launch()
        let scans = OSAllocatedUnfairLock(initialState: [Bool]())
        f.io.beforeInventory = { scans.withLock { $0.append(Thread.isMainThread) } }
        var preparation = [Bool]()
        model.confirmDeselect = {
            preparation = scans.withLock { $0 }
            return false
        }
        model.setControlled(model.snapshot.microphones[0], false)
        f.flush()
        scans.withLock { $0 = [] }
        model.terminationReason = .userQuit
        model.stop()
        try check(!preparation.isEmpty && !preparation.contains(true))
        try check(scans.withLock { !$0.isEmpty && !$0.contains(true) } && f.io.levels["a"]?[mute] == 0)
    }

    test("Audio delivers ordered snapshots and the Privacy warning on main") { f in
        f.defaults.set(["a": "A"], forKey: "controlledInputs")
        try f.prepareSession()
        var snapshots = [Snapshot]()
        var events = [String]()
        var onMain = true
        f.audio.start(target: .muted) { snapshot in
            onMain = onMain && Thread.isMainThread
            snapshots.append(snapshot)
            events.append("snapshot \(snapshot.requestID)")
        }
        f.flush()
        guard let first = snapshots.first else { throw Failure("Missing initial snapshot") }
        f.audio.set(.live, connections: first.connections, requestID: 1)
        f.audio.enablePrivacy(requestID: 2) { devices in
            onMain = onMain && Thread.isMainThread
            events.append("warning " + devices.map(\.uid).joined())
        }
        f.audio.set(.muted, requestID: 3)
        f.flush()
        try check(onMain && events == ["snapshot 0", "snapshot 1", "snapshot 2", "warning a", "snapshot 3"])
        try check(snapshots.map(\.audio) == [.muted, .live, .live, .muted])
    }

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
