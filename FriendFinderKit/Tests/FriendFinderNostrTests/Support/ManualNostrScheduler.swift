import Foundation
@testable import FriendFinderNostr

/// A clock that moves only when the test advances it; due timers run inside `advance`.
final class ManualNostrScheduler: NostrScheduler, @unchecked Sendable {
    private struct Entry {
        let id: Int
        let deadline: Date
        let action: @Sendable () async -> Void
    }

    private final class Handle: NostrScheduledAction, @unchecked Sendable {
        weak var scheduler: ManualNostrScheduler?
        let id: Int

        init(scheduler: ManualNostrScheduler, id: Int) {
            self.scheduler = scheduler
            self.id = id
        }

        func cancel() { scheduler?.cancel(id: id) }
    }

    private let lock = NSLock()
    private var current: Date
    private var entries: [Entry] = []
    private var nextId = 0

    init(now: Date = Date(timeIntervalSince1970: 1_765_500_000)) {
        self.current = now
    }

    func now() -> Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    var pendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return entries.count
    }

    func schedule(after delay: TimeInterval, _ action: @escaping @Sendable () async -> Void) -> NostrScheduledAction {
        lock.lock()
        nextId += 1
        let id = nextId
        entries.append(Entry(id: id, deadline: current.addingTimeInterval(max(0, delay)), action: action))
        lock.unlock()
        return Handle(scheduler: self, id: id)
    }

    private func cancel(id: Int) {
        lock.lock()
        entries.removeAll { $0.id == id }
        lock.unlock()
    }

    /// Moves the clock forward, running every timer that falls due, in deadline order,
    /// each to completion (including timers they schedule within the window).
    func advance(by seconds: TimeInterval) async {
        let target = lock.withLock { current.addingTimeInterval(seconds) }
        while let due = takeNextDue(by: target) {
            await due.action()
        }
        lock.withLock { current = target }
    }

    private func takeNextDue(by target: Date) -> Entry? {
        lock.withLock {
            let due = entries
                .filter { $0.deadline <= target }
                .min { ($0.deadline, $0.id) < ($1.deadline, $1.id) }
            if let due {
                entries.removeAll { $0.id == due.id }
                current = max(current, due.deadline)
            }
            return due
        }
    }
}
