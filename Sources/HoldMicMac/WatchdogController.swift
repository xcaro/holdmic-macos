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
public final class WatchdogController {
    private let queue = DispatchQueue(label: "HoldMic.watchdog")
    private let launch: (UUID) throws -> WatchdogChild
    private let clock: () -> TimeInterval
    private let automatic: Bool
    private var session: UUID?
    private var child: WatchdogChild?
    private var timer: DispatchSourceTimer?
    private var retryAt: TimeInterval?
    private var retries = 0
    private static let backoff: [TimeInterval] = [0.5, 2, 5]
    var changed: (UUID?, WatchdogStatus) -> Void = { _, _ in }

    convenience init(folder: URL) {
        let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/HoldMicWatchdog")
        self.init(automatic: true, clock: { ProcessInfo.processInfo.systemUptime }) { session in
            try WatchdogProcess(executable: executable, folder: folder, session: session)
        }
    }

    init(automatic: Bool, clock: @escaping () -> TimeInterval, launch: @escaping (UUID) throws -> WatchdogChild) {
        self.clock = clock
        self.automatic = automatic
        self.launch = launch
    }

    func protect(_ id: UUID?) {
        queue.async { [self] in
            guard id != session else { return }
            stop()
            guard let id else { return }
            session = id
            report(.starting)
            if automatic {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
                timer.setEventHandler { [weak self] in self?.poll() }
                timer.resume()
                self.timer = timer
            }
            start()
        }
    }

    private func report(_ status: WatchdogStatus) {
        DispatchQueue.main.async { [changed, session] in changed(session, status) }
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

    private func poll() {
        if let child, !child.running { failed() }
        if let retryAt, clock() >= retryAt { start() }
    }

    func retry() {
        queue.async { [self] in
            guard session != nil, child == nil, retryAt == nil else { return }
            retries = 0
            start()
        }
    }

    // The caller has already revoked the session in the durable journal.
    // Even if the pipe is broken, EOF cannot authorize a restore race.
    func disarm() { queue.sync { stop() } }

    private func stop() {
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

    func synchronize() { queue.sync { poll() } }
}
