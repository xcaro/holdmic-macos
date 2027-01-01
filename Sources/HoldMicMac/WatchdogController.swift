import Foundation

public enum WatchdogStatus: Equatable, Sendable {
    case off, starting, armed, retrying, unavailable

    public var warning: String? {
        guard self == .retrying || self == .unavailable else { return nil }
        return "Crash protection is unavailable. Microphone controls still work."
    }
}

protocol WatchdogChild: AnyObject {
    func arm() throws
    func disarm() -> Bool
    var running: Bool { get }
}
extension WatchdogProcess: WatchdogChild {}

/// Pipe handshakes, child reaping and backoff run independently of the
/// shortcut and HAL queues. Only an explicit handoff waits for DISARM.
public final class WatchdogController: Sendable {
    private let worker: SerialWorker<WatchdogState>

    convenience init(folder: URL) {
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HoldMicWatchdog")
        self.init(automatic: true, clock: { ProcessInfo.processInfo.systemUptime }) { session in
            try WatchdogProcess(executable: executable, folder: folder, session: session)
        }
    }

    init(automatic: Bool, clock: @escaping () -> TimeInterval, launch: @escaping (UUID) throws -> WatchdogChild) {
        worker = SerialWorker(label: "HoldMic.watchdog") {
            WatchdogState(automatic: automatic, clock: clock, launch: launch)
        }
    }

    func observe(_ changed: @escaping (UUID?, WatchdogStatus) -> Void) {
        let delivery = MainDelivery<(UUID?, WatchdogStatus)>.notify(changed)
        worker.async { $0.changed = delivery }
    }

    func protect(_ id: UUID?) {
        worker.async { [worker] state in
            state.protect(id, queue: worker.queue) { [weak worker] in
                worker?.perform { $0.poll() }
            }
        }
    }

    func retry() { worker.async { $0.retry() } }

    // The caller has already revoked the session in the durable journal.
    // Even if the pipe is broken, EOF cannot authorize a restore race.
    func disarm() { worker.wait { $0.stop() } }

    func synchronize() { worker.wait { $0.poll() } }
}

private final class WatchdogState {
    private let launch: (UUID) throws -> WatchdogChild
    private let clock: () -> TimeInterval
    private let automatic: Bool
    private var session: UUID?
    private var child: WatchdogChild?
    private var timer: DispatchSourceTimer?
    private var retryAt: TimeInterval?
    private var retries = 0
    private static let backoff: [TimeInterval] = [0.5, 2, 5]
    var changed = MainDelivery<(UUID?, WatchdogStatus)>.inactive

    init(automatic: Bool, clock: @escaping () -> TimeInterval, launch: @escaping (UUID) throws -> WatchdogChild) {
        self.clock = clock
        self.automatic = automatic
        self.launch = launch
    }

    func protect(_ id: UUID?, queue: DispatchQueue, poll: @escaping @Sendable () -> Void) {
        guard id != session else { return }
        stop()
        guard let id else { return }
        session = id
        report(.starting)
        if automatic {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
            timer.setEventHandler(handler: poll)
            timer.resume()
            self.timer = timer
        }
        start()
    }

    private func report(_ status: WatchdogStatus) {
        changed.post((session, status))
    }

    private func start() {
        guard let session else { return }
        retryAt = nil
        do {
            let process = try launch(session)
            try process.arm()
            child = process
            retries = 0
            report(.armed)
        } catch { failed() }
    }

    private func failed() {
        child = nil
        guard retries < Self.backoff.count else {
            report(.unavailable)
            return
        }
        retryAt = clock() + Self.backoff[retries]
        retries += 1
        report(.retrying)
    }

    func poll() {
        if let child, !child.running { failed() }
        if let retryAt, clock() >= retryAt { start() }
    }

    func retry() {
        guard session != nil, child == nil, retryAt == nil else { return }
        retries = 0
        start()
    }

    func stop() {
        guard session != nil else { return }
        timer?.cancel()
        timer = nil
        retryAt = nil
        retries = 0
        session = nil
        _ = child?.disarm()
        child = nil
        report(.off)
    }
}
