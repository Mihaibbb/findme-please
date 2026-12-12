import Foundation

// The mesh's only source of delay (relay jitter). Production runs on the mesh
// queue; tests inject a manual scheduler so timing is deterministic.
// Same idea as Bitchat's `BLEEngineScheduling` (bitchat/Services/BLE/BLEEngineScheduler.swift).

protocol MeshScheduledWork: AnyObject, Sendable {
    /// Prevents the work from running if it has not started yet.
    func cancel()
}

protocol MeshScheduler: Sendable {
    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> MeshScheduledWork
}

/// Runs work on the queue given at init, after the delay, unless cancelled first.
struct DispatchMeshScheduler: MeshScheduler {
    private let queue: DispatchQueue

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func schedule(after delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> MeshScheduledWork {
        let item = DispatchWorkItem(block: work)
        queue.asyncAfter(deadline: .now() + delay, execute: item)
        return DispatchScheduledWork(item: item)
    }
}

private final class DispatchScheduledWork: MeshScheduledWork, @unchecked Sendable {
    // DispatchWorkItem is thread-safe; cancel() may be called from any queue.
    private let item: DispatchWorkItem

    init(item: DispatchWorkItem) {
        self.item = item
    }

    func cancel() {
        item.cancel()
    }
}
