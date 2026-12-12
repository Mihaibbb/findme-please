import Foundation

/// Fans values out to any number of `AsyncStream`s.
///
/// With `replaysLatest`, every new stream first yields the latest value, then later ones.
/// Each stream buffers only its newest `bufferSize` values, so a slow or abandoned reader
/// never blocks the sender or other readers. `finish()` (or deinit) ends every stream.
final class Broadcaster<Value: Sendable>: @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.

    private let lock = NSLock()
    private let bufferSize: Int
    private let replaysLatest: Bool
    private var latest: Value?
    private var continuations: [UInt64: AsyncStream<Value>.Continuation] = [:]
    private var nextID: UInt64 = 0
    private var isFinished = false

    /// - Parameters:
    ///   - initial: The value replayed to the first readers; ignored without `replaysLatest`.
    ///   - replaysLatest: Whether new streams start with the latest value.
    ///   - bufferSize: How many of the newest values each stream keeps while its reader is busy.
    init(initial: Value?, replaysLatest: Bool, bufferSize: Int) {
        self.latest = replaysLatest ? initial : nil
        self.replaysLatest = replaysLatest
        self.bufferSize = max(1, bufferSize)
    }

    deinit {
        finish()
    }

    /// A new stream for one reader.
    func stream() -> AsyncStream<Value> {
        let (stream, continuation) = AsyncStream.makeStream(
            of: Value.self,
            bufferingPolicy: .bufferingNewest(bufferSize)
        )
        lock.lock()
        if isFinished {
            lock.unlock()
            continuation.finish()
            return stream
        }
        let id = nextID
        nextID &+= 1
        if let latest {
            continuation.yield(latest)
        }
        continuations[id] = continuation
        lock.unlock()

        continuation.onTermination = { [weak self] _ in
            self?.remove(id)
        }
        return stream
    }

    /// Sends `value` to every stream and keeps it as the latest.
    func send(_ value: Value) {
        lock.lock()
        defer { lock.unlock() }
        guard !isFinished else { return }
        if replaysLatest {
            latest = value
        }
        // Yielding under the lock keeps the replay and live values of a new stream in order.
        // `yield` never calls back into this object.
        for continuation in continuations.values {
            continuation.yield(value)
        }
    }

    /// Ends every stream; later streams finish at once.
    func finish() {
        lock.lock()
        isFinished = true
        let current = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        // `finish` runs `onTermination`, which takes the lock: call it outside.
        for continuation in current {
            continuation.finish()
        }
    }

    /// Number of live streams, for tests.
    var subscriberCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return continuations.count
    }

    private func remove(_ id: UInt64) {
        lock.lock()
        continuations[id] = nil
        lock.unlock()
    }
}

extension Broadcaster where Value: Equatable {
    /// Sends `value` only when it differs from the latest one.
    func update(_ value: Value) {
        lock.lock()
        let unchanged = replaysLatest && latest == value
        lock.unlock()
        if !unchanged {
            send(value)
        }
    }
}
