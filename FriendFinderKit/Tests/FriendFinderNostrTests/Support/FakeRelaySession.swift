import Foundation
@testable import FriendFinderNostr

/// Something a test can wait on without sleeping: each waiter is resumed when
/// its condition becomes true after a state change.
class ConditionWaiters: @unchecked Sendable {
    let lock = NSLock()
    private var waiters: [(condition: () -> Bool, continuation: CheckedContinuation<Void, Never>)] = []

    /// Waits until `condition` (evaluated under the lock) holds.
    func wait(until condition: @escaping () -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if condition() {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append((condition, continuation))
                lock.unlock()
            }
        }
    }

    /// Call with the lock held after changing state; returns the continuations to resume after unlocking.
    func takeSatisfiedWaiters() -> [CheckedContinuation<Void, Never>] {
        var ready: [CheckedContinuation<Void, Never>] = []
        waiters.removeAll { waiter in
            if waiter.condition() {
                ready.append(waiter.continuation)
                return true
            }
            return false
        }
        return ready
    }

    /// Runs `change` under the lock, then resumes the waiters it satisfied.
    func mutate<T>(_ change: () -> T) -> T {
        lock.lock()
        let result = change()
        let ready = takeSatisfiedWaiters()
        lock.unlock()
        ready.forEach { $0.resume() }
        return result
    }
}

/// A WebSocket that records what the pool sends and delivers what the test injects.
final class FakeRelayConnection: ConditionWaiters, NostrRelayConnectionProtocol, @unchecked Sendable {
    typealias Message = URLSessionWebSocketTask.Message

    let url: URL
    private var sentFrames: [String] = []
    private var pendingReceive: (@Sendable (Result<Message, Error>) -> Void)?
    private var queued: [Result<Message, Error>] = []
    private var receiveCalls = 0
    private var deliveredCount = 0
    private var isCancelled = false
    private var sendError: Error?
    private var answersPings = true

    init(url: URL) {
        self.url = url
    }

    // MARK: Test side

    var sent: [String] { lock.lock(); defer { lock.unlock() }; return sentFrames }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return isCancelled }

    /// Makes every later send fail with `error`.
    func failSends(with error: Error) {
        mutate { sendError = error }
    }

    func setAnswersPings(_ answers: Bool) {
        mutate { answersPings = answers }
    }

    /// Waits until the pool has sent at least `count` frames on this socket.
    func waitForSent(count: Int) async {
        await wait { [unowned self] in sentFrames.count >= count }
    }

    /// Waits until the pool has sent `index + 1` frames matching `predicate`, and returns the last of them.
    func waitForFrame(index: Int = 0, where predicate: @escaping (String) -> Bool) async -> String {
        await wait { [unowned self] in sentFrames.filter(predicate).count > index }
        return sent.filter(predicate)[index]
    }

    func waitUntilCancelled() async {
        await wait { [unowned self] in isCancelled }
    }

    /// Delivers a text frame and returns once the pool has handled it
    /// (it asked for the next frame, or closed the socket).
    func deliver(_ text: String) async {
        await push(.success(.string(text)))
    }

    /// Fails the pending receive and returns once the pool has closed this socket.
    func fail(with error: Error) async {
        await push(.failure(error))
        await waitUntilCancelled()
    }

    private func push(_ result: Result<Message, Error>) async {
        let (handler, target): ((@Sendable (Result<Message, Error>) -> Void)?, Int) = mutate {
            deliveredCount += 1
            if let handler = pendingReceive {
                pendingReceive = nil
                return (handler, deliveredCount)
            }
            queued.append(result)
            return (nil, deliveredCount)
        }
        handler?(result)
        if case .success = result {
            await wait { [unowned self] in receiveCalls > target || isCancelled }
        }
    }

    // MARK: NostrRelayConnectionProtocol

    func resume() {}

    func cancel(with closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        let handler: (@Sendable (Result<Message, Error>) -> Void)? = mutate {
            isCancelled = true
            let handler = pendingReceive
            pendingReceive = nil
            return handler
        }
        handler?(.failure(URLError(.cancelled)))
    }

    func send(_ message: Message, completionHandler: @escaping @Sendable (Error?) -> Void) {
        let error: Error? = mutate {
            if case .string(let text) = message {
                sentFrames.append(text)
            }
            return sendError
        }
        completionHandler(error)
    }

    func receive(completionHandler: @escaping @Sendable (Result<Message, Error>) -> Void) {
        let next: Result<Message, Error>? = mutate {
            receiveCalls += 1
            if !queued.isEmpty {
                return queued.removeFirst()
            }
            if isCancelled {
                return .failure(URLError(.cancelled))
            }
            pendingReceive = completionHandler
            return nil
        }
        if let next {
            completionHandler(next)
        }
    }

    func sendPing(pongReceiveHandler: @escaping @Sendable (Error?) -> Void) {
        let answers = mutate { answersPings }
        if answers {
            pongReceiveHandler(nil)
        }
    }
}

/// Hands out fake connections and lets tests wait for them.
final class FakeRelaySession: ConditionWaiters, NostrRelaySessionProtocol, @unchecked Sendable {
    private var created: [FakeRelayConnection] = []
    private var configure: (@Sendable (FakeRelayConnection) -> Void)?

    /// Runs `configure` on every connection when it is created, before the pool uses it.
    func onCreate(_ configure: @escaping @Sendable (FakeRelayConnection) -> Void) {
        mutate { self.configure = configure }
    }

    func webSocketTask(with url: URL) -> NostrRelayConnectionProtocol {
        let connection = FakeRelayConnection(url: url)
        let configure = mutate { self.configure }
        configure?(connection)
        mutate { created.append(connection) }
        return connection
    }

    func connections(to url: URL) -> [FakeRelayConnection] {
        lock.lock(); defer { lock.unlock() }
        return created.filter { $0.url == url }
    }

    /// Waits for the `index`-th (0-based) connection to `url`.
    func connection(to url: URL, index: Int = 0) async -> FakeRelayConnection {
        await wait { [unowned self] in created.filter { $0.url == url }.count > index }
        return connections(to: url)[index]
    }
}
