import Foundation

/// Time and timers for the relay pool and the transport, injectable so tests
/// control them without sleeping.
protocol NostrScheduler: Sendable {
    func now() -> Date

    /// Runs `action` once, `delay` seconds from now, unless the returned handle is cancelled first.
    @discardableResult
    func schedule(after delay: TimeInterval, _ action: @escaping @Sendable () async -> Void) -> NostrScheduledAction
}

protocol NostrScheduledAction: Sendable {
    func cancel()
}

/// Wall-clock time and `Task.sleep` timers.
struct SystemNostrScheduler: NostrScheduler {
    func now() -> Date { Date() }

    func schedule(after delay: TimeInterval, _ action: @escaping @Sendable () async -> Void) -> NostrScheduledAction {
        let task = Task {
            let nanoseconds = UInt64(max(0, delay) * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            await action()
        }
        return TaskScheduledAction(task: task)
    }
}

private struct TaskScheduledAction: NostrScheduledAction {
    let task: Task<Void, Never>

    func cancel() { task.cancel() }
}
