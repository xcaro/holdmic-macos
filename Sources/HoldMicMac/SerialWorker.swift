import Foundation
import os

/// Only the serial queue may borrow the worker's private, non-Sendable state.
/// Commands and results can cross queues. The state itself never does.
final class SerialWorker<State>: Sendable {
    let queue: DispatchQueue
    private let storage: OSAllocatedUnfairLock<State>

    init(label: String, qos: DispatchQoS = .unspecified, makeState: () -> State) {
        queue = DispatchQueue(label: label, qos: qos)
        // Build a fresh owner here, before publishing this worker. Swift 5.9's
        // initialState: requires Sendable even for exclusively owned resources.
        storage = OSAllocatedUnfairLock(uncheckedState: makeState())
    }

    func async(_ command: @escaping @Sendable (State) -> Void) {
        queue.async { [self] in perform(command) }
    }

    func perform<Value: Sendable>(_ command: @Sendable (State) -> Value) -> Value {
        dispatchPrecondition(condition: .onQueue(queue))
        return storage.withLock { command($0) }
    }

    // DispatchQueue.sync may run on the caller. Enqueue first so the caller
    // can wait for a handoff without doing HAL or pipe I/O on the main thread.
    func wait<Value: Sendable>(_ command: @escaping @Sendable (State) -> Value) -> Value {
        dispatchPrecondition(condition: .notOnQueue(queue))
        let result = OSAllocatedUnfairLock<Value?>(initialState: nil)
        let work = DispatchWorkItem { @Sendable [self] in
            let value = perform(command)
            result.withLock { $0 = value }
        }
        queue.async(execute: work)
        work.wait()
        return result.withLock { $0! }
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
