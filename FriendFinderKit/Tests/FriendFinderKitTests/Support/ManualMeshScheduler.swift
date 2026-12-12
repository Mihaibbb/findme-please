import Foundation
@testable import FriendFinderKit

/// A `MeshScheduler` whose virtual time only moves when a test moves it.
/// Work runs on the calling (test) thread, in due order; ties run in scheduling order.
/// It is independent of any `WallClock`.
final class ManualMeshScheduler: MeshScheduler, @unchecked Sendable {
    private final class Item: MeshScheduledWork, @unchecked Sendable {
        let due: TimeInterval
        let order: Int
        let work: @Sendable () -> Void
        private let lock = NSLock()
        private var cancelled = false

        init(due: TimeInterval, order: Int, work: @escaping @Sendable () -> Void) {
            self.due = due
            self.order = order
            self.work = work
        }

        var isCancelled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return cancelled
        }

        func cancel() {
            lock.lock()
            cancelled = true
            lock.unlock()
        }
    }

    private let lock = NSLock()
    private var items: [Item] = []
    private var nextOrder = 0
    private var currentTime: TimeInterval = 0

    /// Virtual seconds elapsed since creation.
    var now: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return currentTime
    }

    /// Scheduled work that has neither run nor been cancelled.
    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return items.filter { !$0.isCancelled }.count
    }

    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> MeshScheduledWork {
        lock.lock()
        defer { lock.unlock() }
        let item = Item(due: currentTime + max(0, delay), order: nextOrder, work: work)
        nextOrder += 1
        items.append(item)
        return item
    }

    /// Advances to the earliest pending work and runs it. Returns `false` if nothing is pending.
    @discardableResult
    func runNext() -> Bool {
        guard let item = popNext(dueBy: nil) else { return false }
        item.work()
        return true
    }

    /// Runs everything pending, including work scheduled while running, in due order.
    func runAll() {
        var iterations = 0
        while runNext() {
            iterations += 1
            precondition(iterations < 100_000, "ManualMeshScheduler.runAll does not settle")
        }
    }

    /// Advances virtual time by `interval` and runs, in due order, all work due by then.
    func runDue(advancing interval: TimeInterval) {
        let deadline = now + interval
        while let item = popNext(dueBy: deadline) {
            item.work()
        }
        lock.lock()
        currentTime = max(currentTime, deadline)
        lock.unlock()
    }

    private func popNext(dueBy deadline: TimeInterval?) -> Item? {
        lock.lock()
        defer { lock.unlock() }
        items.removeAll { $0.isCancelled }
        guard let next = items.min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) else { return nil }
        if let deadline, next.due > deadline { return nil }
        items.removeAll { $0 === next }
        currentTime = max(currentTime, next.due)
        return next
    }
}
