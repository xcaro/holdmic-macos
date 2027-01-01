import Foundation
import os

/// Only the serial queue may borrow the worker's private, non-Sendable state.
/// Commands and results can cross queues. The state itself never does.
final class SerialWorker<State>: Sendable {
    private enum Storage {
        case loading((SerialWorker) throws -> State)
        case ready(State)
        case released
    }

    let queue: DispatchQueue
    private let storage: OSAllocatedUnfairLock<Storage>

    private init(label: String, qos: DispatchQoS, initial: Storage) {
        queue = DispatchQueue(label: label, qos: qos)
        // A fresh, privately owned state or factory may contain non-Sendable
        // dependencies. All subsequent access uses checked withLock on queue.
        storage = OSAllocatedUnfairLock(uncheckedState: initial)
    }

    convenience init(label: String, makeState: () -> State) {
        self.init(label: label, qos: .unspecified, initial: .ready(makeState()))
    }

    // Finish reading or migrating the journal on the queue before returning.
    convenience init(label: String, qos: DispatchQoS, load: @escaping (SerialWorker) throws -> State) throws {
        self.init(label: label, qos: qos, initial: .loading(load))
        try enqueueAndWait { [self] in
            Result {
                try storage.withLock { state in
                    guard case .loading(let build) = state else { preconditionFailure("Already loaded") }
                    state = .ready(try build(self))
                }
            }
        }.get()
    }

    func async(_ command: @escaping @Sendable (State) -> Void) {
        queue.async { [self] in perform(command) }
    }

    func perform<Value: Sendable>(_ command: @Sendable (State) -> Value) -> Value {
        dispatchPrecondition(condition: .onQueue(queue))
        return storage.withLock { state in
            guard case .ready(let value) = state else { preconditionFailure("Worker is not ready") }
            return command(value)
        }
    }

    // DispatchQueue.sync may run on the caller. Enqueue first so the caller
    // can wait for a handoff without doing HAL or pipe I/O on the main thread.
    func wait<Value: Sendable>(_ command: @escaping @Sendable (State) -> Value) -> Value {
        dispatchPrecondition(condition: .notOnQueue(queue))
        return enqueueAndWait { [self] in perform(command) }
    }

    private func enqueueAndWait<Value: Sendable>(_ command: @escaping @Sendable () -> Value) -> Value {
        let result = OSAllocatedUnfairLock<Value?>(initialState: nil)
        let work = DispatchWorkItem { @Sendable in
            let value = command()
            result.withLock { $0 = value }
        }
        queue.async(execute: work)
        work.wait()
        return result.withLock { $0! }
    }

    deinit {
        // Destructors can call HAL (InputObserver removes its listeners).
        // Drop the last state reference on its own queue, after any callbacks.
        queue.async { [storage] in
            storage.withLock { $0 = .released }
        }
    }
}

/// Preserve the synchronous callback signatures used by the app. Only the
/// main actor invokes a registered handler, with values in publication order.
@MainActor
enum MainDelivery<Value: Sendable> {
    case inactive
    case notify(@MainActor (Value) -> Void)

    nonisolated func post(_ value: Value) {
        DispatchQueue.main.async {
            if case .notify(let handler) = self { handler(value) }
        }
    }
}
