import Foundation
@testable import FriendFinderKit

/// A shared in-memory internet relay with one `InternetTransport` handle per client, so
/// several test nodes can talk through it. Like the real contract, it keeps each packet for
/// `retention` seconds (10 minutes) and keeps no history; `fetch` returns what was stored
/// for the group at or after `since`, each packet twice when `returnsDuplicates` is set.
///
/// Time comes from the test's `WallClock`. Latency is in the same manual terms: a call with
/// latency parks until the test's `MeshScheduler` reaches it (`waitUntilParked` lets a test
/// wait for the call to arrive before advancing). A cancelled call stops waiting and throws.
final class InMemoryInternet: @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.

    struct StoredPacket: Equatable, Sendable {
        let packet: Data
        let group: GroupTag
        let storedAt: Date
        let client: String
    }

    struct FetchCall: Equatable, Sendable {
        let group: GroupTag
        let since: Date
        let calledAt: Date
    }

    enum TransportError: Error, Equatable {
        case offline
    }

    /// One client's view of the internet.
    final class Client: InternetTransport, @unchecked Sendable {
        // @unchecked: immutable; all state lives in `internet` under its lock.
        let name: String
        private let internet: InMemoryInternet

        fileprivate init(name: String, internet: InMemoryInternet) {
            self.name = name
            self.internet = internet
        }

        func publish(_ packet: Data, group: GroupTag) async throws {
            try await internet.publish(packet, group: group, client: name)
        }

        func fetch(group: GroupTag, since: Date) async throws -> [Data] {
            try await internet.fetch(group: group, since: since, client: name)
        }

        /// When `true`, every call is counted, then throws `TransportError.offline` at once.
        var isOffline: Bool {
            get { internet.withState(of: name) { $0.isOffline } }
            set { internet.withState(of: name) { $0.isOffline = newValue } }
        }

        /// Seconds of scheduler time each call takes. 0 answers without parking.
        var latency: TimeInterval {
            get { internet.withState(of: name) { $0.latency } }
            set { internet.withState(of: name) { $0.latency = newValue } }
        }

        var publishCallCount: Int { internet.withState(of: name) { $0.publishCalls } }
        var fetchCallCount: Int { internet.withState(of: name) { $0.fetchCalls.count } }
        var fetchCalls: [FetchCall] { internet.withState(of: name) { $0.fetchCalls } }
        /// The most fetches this client ever had running at once.
        var maxConcurrentFetches: Int { internet.withState(of: name) { $0.maxConcurrentFetches } }
    }

    fileprivate struct ClientState {
        var isOffline = false
        var latency: TimeInterval = 0
        var publishCalls = 0
        var fetchCalls: [FetchCall] = []
        var activeFetches = 0
        var maxConcurrentFetches = 0
    }

    /// One parked call: resumed once, by the scheduler or by cancellation.
    private final class Parking: @unchecked Sendable {
        // @unchecked: every mutable property is guarded by `lock`.
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?
        private var outcome: Result<Void, Error>?
        private var work: MeshScheduledWork?
        private var done = false

        /// Returns `true` the first time only.
        func attach(_ continuation: CheckedContinuation<Void, Error>, work: MeshScheduledWork) -> Bool {
            lock.lock()
            if let outcome {
                lock.unlock()
                work.cancel()
                continuation.resume(with: outcome)
                return false
            }
            self.continuation = continuation
            self.work = work
            lock.unlock()
            return true
        }

        /// Resumes the call; later calls do nothing. Returns `true` if this call resumed it.
        @discardableResult
        func resume(_ result: Result<Void, Error>) -> Bool {
            lock.lock()
            guard !done else {
                lock.unlock()
                return false
            }
            done = true
            outcome = result
            let continuation = self.continuation
            let work = self.work
            self.continuation = nil
            self.work = nil
            lock.unlock()
            work?.cancel()
            continuation?.resume(with: result)
            return continuation != nil
        }
    }

    let retention: TimeInterval
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let lock = NSLock()
    private var stored: [StoredPacket] = []
    private var clients: [String: ClientState] = [:]
    private var duplicates = false
    private var parked = 0
    private var parkedTotal = 0
    private var parkedWaiters: [ParkedWaiter] = []

    private struct ParkedWaiter {
        /// Takes the calls parked now and the calls ever parked.
        let isSatisfied: (Int, Int) -> Bool
        let continuation: CheckedContinuation<Void, Never>
    }

    init(clock: WallClock, scheduler: MeshScheduler, retention: TimeInterval = 600) {
        self.clock = clock
        self.scheduler = scheduler
        self.retention = retention
    }

    /// A new handle; handles with the same name share their settings and counters.
    func client(_ name: String) -> Client {
        withState(of: name) { _ in }
        return Client(name: name, internet: self)
    }

    /// When `true`, `fetch` returns every packet twice.
    var returnsDuplicates: Bool {
        get { locked { duplicates } }
        set { locked { duplicates = newValue } }
    }

    /// The packets still kept for `group`, oldest first.
    func packets(for group: GroupTag) -> [StoredPacket] {
        let now = clock.now()
        return locked {
            pruneLocked(now: now)
            return stored.filter { $0.group == group }
        }
    }

    /// Every packet still kept, oldest first.
    var allPackets: [StoredPacket] {
        let now = clock.now()
        return locked {
            pruneLocked(now: now)
            return stored
        }
    }

    /// Calls waiting for the scheduler.
    var parkedCount: Int { locked { parked } }

    /// Calls that ever parked.
    var parkedTotalCount: Int { locked { parkedTotal } }

    /// Returns once at least `count` calls are parked at the same time.
    func waitUntilParked(_ count: Int = 1) async {
        await waitForParking { parked, _ in parked >= count }
    }

    /// Returns once at least `total` calls have parked since the internet was created.
    func waitForParkedCalls(total: Int) async {
        await waitForParking { _, everParked in everParked >= total }
    }

    private func waitForParking(_ isSatisfied: @escaping (Int, Int) -> Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isSatisfied(parked, parkedTotal) {
                lock.unlock()
                continuation.resume()
            } else {
                parkedWaiters.append(ParkedWaiter(isSatisfied: isSatisfied, continuation: continuation))
                lock.unlock()
            }
        }
    }

    // MARK: Transport

    fileprivate func publish(_ packet: Data, group: GroupTag, client: String) async throws {
        let latency = try begin(client) { state in
            state.publishCalls += 1
        }
        try await park(latency)
        let now = clock.now()
        locked {
            pruneLocked(now: now)
            stored.append(StoredPacket(packet: packet, group: group, storedAt: now, client: client))
        }
    }

    fileprivate func fetch(group: GroupTag, since: Date, client: String) async throws -> [Data] {
        let calledAt = clock.now()
        let latency = try begin(client) { state in
            state.fetchCalls.append(FetchCall(group: group, since: since, calledAt: calledAt))
        }
        withState(of: client) { state in
            state.activeFetches += 1
            state.maxConcurrentFetches = max(state.maxConcurrentFetches, state.activeFetches)
        }
        defer { withState(of: client) { $0.activeFetches -= 1 } }
        try await park(latency)
        let now = clock.now()
        return locked {
            pruneLocked(now: now)
            let packets = stored.filter { $0.group == group && $0.storedAt >= since }.map(\.packet)
            return duplicates ? packets.flatMap { [$0, $0] } : packets
        }
    }

    /// Counts the call, even when offline, then returns its latency or throws if offline.
    private func begin(_ client: String, _ count: (inout ClientState) -> Void) throws -> TimeInterval {
        try withState(of: client) { state in
            count(&state)
            guard !state.isOffline else { throw TransportError.offline }
            return state.latency
        }
    }

    private func park(_ latency: TimeInterval) async throws {
        guard latency > 0 else { return }
        try Task.checkCancellation()
        let parking = Parking()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let work = scheduler.schedule(after: latency) { [weak self] in
                    if parking.resume(.success(())) { self?.unpark() }
                }
                if parking.attach(continuation, work: work) { markParked() }
            }
        } onCancel: { [weak self] in
            if parking.resume(.failure(CancellationError())) { self?.unpark() }
        }
    }

    private func markParked() {
        lock.lock()
        parked += 1
        parkedTotal += 1
        let (current, total) = (parked, parkedTotal)
        let ready = parkedWaiters.filter { $0.isSatisfied(current, total) }
        parkedWaiters.removeAll { $0.isSatisfied(current, total) }
        lock.unlock()
        for waiter in ready { waiter.continuation.resume() }
    }

    private func unpark() {
        locked { parked -= 1 }
    }

    // MARK: State

    fileprivate func withState<T>(of client: String, _ body: (inout ClientState) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        var state = clients[client] ?? ClientState()
        defer { clients[client] = state }
        return try body(&state)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func pruneLocked(now: Date) {
        stored.removeAll { now.timeIntervalSince($0.storedAt) > retention }
    }
}
