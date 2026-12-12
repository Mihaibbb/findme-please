import Foundation

/// A repeating timer on top of `MeshScheduler`. The next firing is scheduled before the
/// handler runs, on the scheduler's thread, so the period does not drift with the
/// handler's queue and a manual scheduler sees a deterministic schedule.
final class RepeatingTick: @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.

    private let lock = NSLock()
    private let scheduler: MeshScheduler
    private var work: MeshScheduledWork?
    private var generation: UInt64 = 0

    init(scheduler: MeshScheduler) {
        self.scheduler = scheduler
    }

    deinit {
        work?.cancel()
    }

    /// (Re)starts the timer: `handler` runs every `interval` seconds, first after one interval.
    /// `handler` runs on the scheduler's thread; it should only hop to its own queue.
    func start(interval: TimeInterval, handler: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        work?.cancel()
        generation &+= 1
        scheduleLocked(interval: interval, generation: generation, handler: handler)
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        generation &+= 1
        work?.cancel()
        work = nil
    }

    private func scheduleLocked(interval: TimeInterval, generation scheduled: UInt64, handler: @escaping @Sendable () -> Void) {
        work = scheduler.schedule(after: interval) { [weak self] in
            self?.fire(interval: interval, generation: scheduled, handler: handler)
        }
    }

    private func fire(interval: TimeInterval, generation fired: UInt64, handler: @escaping @Sendable () -> Void) {
        lock.lock()
        guard fired == generation else {
            lock.unlock()
            return
        }
        scheduleLocked(interval: interval, generation: fired, handler: handler)
        lock.unlock()
        handler()
    }
}
