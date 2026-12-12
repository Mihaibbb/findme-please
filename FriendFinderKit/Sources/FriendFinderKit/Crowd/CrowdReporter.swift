import Foundation
import os

extension Log {
    static let crowd = Logger(subsystem: "app.findme.FriendFinderKit", category: "crowd")
}

/// Counters of `CrowdReporter`, for diagnostics and tests. Never carries a cell or a token.
struct CrowdReporterCounters: Sendable, Equatable {
    var reportsSent = 0
    var reportFailures = 0
    var fetchesDone = 0
    var fetchFailures = 0
}

/// Tells the crowd backend which grid cell this phone is in, under a rotating random token,
/// while the user shares; and fetches the counts around the phone, whether or not it shares.
///
/// Reports go out only while started, sharing, and the last fix is fresh and accurate:
/// one every `reportInterval`, and at once when the cell changes, never closer together than
/// `minimumReportSpacing`. The token is replaced every `tokenLifetime` plus or minus up to
/// `tokenLifetimeJitter`, and whenever sharing is turned on or the reporter starts.
/// Counts are fetched every `fetchInterval` while started and a fix exists.
///
/// Never logs a cell, a token or a coordinate; failures are counted and logged by kind only,
/// and never reach the caller.
///
/// Concurrency: one private serial queue owns every mutable property, as in
/// `InternetCourier`. The public methods enter it synchronously (inline when already on it,
/// so the snapshot handler may call them). Service calls run in `Task`s that hop back onto
/// the queue with their result. The snapshot handler is invoked on the queue.
final class CrowdReporter: @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable or thread-safe.

    typealias Fix = (coordinate: Coordinate, accuracyMeters: Double, time: Date)
    typealias SnapshotHandler = @Sendable (CrowdSnapshot) -> Void
    /// Gets each failure's log line: fixed wording and an error type name, never data.
    typealias FailureHandler = @Sendable (String) -> Void

    private enum Kind {
        case report
        case fetch

        /// Used in log lines; never carries data.
        var label: String {
            switch self {
            case .report: return "crowd report"
            case .fetch: return "crowd fetch"
            }
        }
    }

    private enum Outcome: Sendable {
        case reported
        case fetched(CrowdCounts)
        case failed(String)
    }

    private struct Request {
        let id: UInt64
        let task: Task<Void, Never>
        let timeout: MeshScheduledWork

        func cancel() {
            task.cancel()
            timeout.cancel()
        }
    }

    /// Wraps the injected generator so it can be stored and used with `inout`.
    private struct AnyGenerator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    private static let logCapacity = 64

    private let service: any CrowdService
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let config: CrowdConfig
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.crowd")
    private let queueKey = DispatchSpecificKey<Void>()

    // MARK: Queue-confined state

    private var random: AnyGenerator
    private var isStarted = false
    private var isSharing = false
    private var fix: Fix?
    private var token: String?
    private var tokenWork: MeshScheduledWork?
    private var tokenGeneration: UInt64 = 0
    private var reportWork: MeshScheduledWork?
    private var fetchWork: MeshScheduledWork?
    private var lastReportAt: Date?
    private var lastReportedCell: CrowdCell?
    private var reportRequest: Request?
    private var fetchRequest: Request?
    private var nextRequestID: UInt64 = 0
    private var snapshotValue = CrowdSnapshot.empty
    private var snapshotHandler: SnapshotHandler?
    private var failureHandler: FailureHandler?
    private var countersValue = CrowdReporterCounters()
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var recentLogLines: [String] = []

    init(
        service: any CrowdService,
        clock: WallClock,
        scheduler: MeshScheduler,
        config: CrowdConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.service = service
        self.clock = clock
        self.scheduler = scheduler
        self.config = config
        self.random = AnyGenerator(base: random)
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        tokenWork?.cancel()
        reportWork?.cancel()
        fetchWork?.cancel()
        reportRequest?.cancel()
        fetchRequest?.cancel()
        for waiter in idleWaiters { waiter.resume() }
    }

    // MARK: Public surface

    func start() {
        sync {
            guard !isStarted else { return }
            isStarted = true
            note("started")
            if isSharing { renewToken() }
            scheduleReport()
            if fix != nil { fetchNow() }
        }
    }

    func stop() {
        sync {
            guard isStarted else { return }
            isStarted = false
            cancelReporting()
            fetchWork?.cancel()
            fetchWork = nil
            fetchRequest?.cancel()
            fetchRequest = nil
            note("stopped")
            setSnapshot(.empty)
            resumeIdleWaitersIfIdle()
        }
    }

    /// Turns contributing on or off. Off stops reports at once, including one in flight,
    /// and forgets the token; on picks a new token.
    func setSharing(_ on: Bool) {
        sync {
            guard on != isSharing else { return }
            isSharing = on
            if on {
                note("sharing on")
                // A new token is a new anonymous phone: report its cell, within the spacing rule.
                lastReportedCell = nil
                if isStarted { renewToken() }
                scheduleReport()
            } else {
                note("sharing off")
                cancelReporting()
                resumeIdleWaitersIfIdle()
            }
        }
    }

    /// The latest location fix, or `nil` when there is none.
    func update(fix newFix: Fix?) {
        sync {
            let hadFix = fix != nil
            fix = newFix
            guard isStarted, newFix != nil else { return }
            scheduleReport()
            if !hadFix, fetchWork == nil, fetchRequest == nil { fetchNow() }
        }
    }

    func setSnapshotHandler(_ handler: @escaping SnapshotHandler) {
        sync { snapshotHandler = handler }
    }

    /// Called on the queue for every failed or timed-out report or fetch.
    func setFailureHandler(_ handler: @escaping FailureHandler) {
        sync { failureHandler = handler }
    }

    func snapshot() -> CrowdSnapshot {
        sync { snapshotValue }
    }

    func counters() -> CrowdReporterCounters {
        sync { countersValue }
    }

    /// Resumes once no service call is running.
    func waitUntilIdle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if isIdle { continuation.resume() } else { idleWaiters.append(continuation) }
            }
        }
    }

    /// The current token, for tests. Never log it.
    func currentToken() -> String? {
        sync { token }
    }

    func recentLog() -> [String] {
        sync { recentLogLines }
    }

    // MARK: Token

    private func renewToken() {
        tokenWork?.cancel()
        var bytes = [UInt8](repeating: 0, count: max(1, config.tokenByteCount))
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max, using: &random) }
        token = bytes.map { String(format: "%02x", $0) }.joined()
        let jitter = config.tokenLifetimeJitter > 0
            ? Double.random(in: -config.tokenLifetimeJitter ... config.tokenLifetimeJitter, using: &random)
            : 0
        let lifetime = max(1, config.tokenLifetime + jitter)
        tokenGeneration &+= 1
        let generation = tokenGeneration
        tokenWork = scheduler.schedule(after: lifetime) { [weak self] in
            guard let self else { return }
            self.queue.async { self.tokenExpired(generation) }
        }
    }

    private func tokenExpired(_ generation: UInt64) {
        guard isStarted, isSharing, tokenWork != nil, generation == tokenGeneration else { return }
        renewToken()
        note("token renewed")
    }

    // MARK: Reports

    private func cancelReporting() {
        tokenWork?.cancel()
        tokenWork = nil
        tokenGeneration &+= 1
        token = nil
        reportWork?.cancel()
        reportWork = nil
        reportRequest?.cancel()
        reportRequest = nil
    }

    /// (Re)plans the next report: at once if due, otherwise when it falls due.
    private func scheduleReport() {
        reportWork?.cancel()
        reportWork = nil
        guard isStarted, isSharing, let fix else { return }
        let now = clock.now()
        let due: Date
        if let lastReportAt {
            let cellChanged = CrowdCell.containing(fix.coordinate) != lastReportedCell
            due = lastReportAt.addingTimeInterval(cellChanged ? config.minimumReportSpacing : config.reportInterval)
        } else {
            due = now
        }
        let delay = due.timeIntervalSince(now)
        if delay <= 0, reportIfEligible() { return }
        // Not eligible now (stale fix, call in flight): look again later; a new fix or the
        // end of the call also looks again.
        reportWork = scheduler.schedule(after: delay > 0 ? delay : config.reportInterval) { [weak self] in
            guard let self else { return }
            self.queue.async { self.reportDue() }
        }
    }

    private func reportDue() {
        guard reportWork != nil else { return }
        reportWork = nil
        scheduleReport()
    }

    /// Sends a report if every condition holds. Returns `true` when one was launched.
    private func reportIfEligible() -> Bool {
        guard isStarted, isSharing, reportRequest == nil, let token, let fix else { return false }
        let now = clock.now()
        guard now.timeIntervalSince(fix.time) <= config.maxFixAge,
              fix.accuracyMeters >= 0,
              fix.accuracyMeters <= config.maxAccuracyMeters else { return false }
        let cell = CrowdCell.containing(fix.coordinate)
        lastReportAt = now
        lastReportedCell = cell
        let report = CrowdReport(cell: cell, token: token)
        reportRequest = launch(.report) { service in
            try await service.report([report])
            return .reported
        }
        // The next regular report.
        reportWork = scheduler.schedule(after: config.reportInterval) { [weak self] in
            guard let self else { return }
            self.queue.async { self.reportDue() }
        }
        return true
    }

    // MARK: Counts

    private func fetchNow() {
        fetchWork?.cancel()
        fetchWork = scheduler.schedule(after: config.fetchInterval) { [weak self] in
            guard let self else { return }
            self.queue.async { self.fetchDue() }
        }
        guard isStarted, fetchRequest == nil, let fix else { return }
        let cell = CrowdCell.containing(fix.coordinate)
        let radius = config.fetchRadius
        fetchRequest = launch(.fetch) { service in
            .fetched(try await service.counts(around: cell, radius: radius))
        }
    }

    private func fetchDue() {
        guard isStarted, fetchWork != nil else { return }
        fetchWork = nil
        fetchNow()
    }

    // MARK: Requests

    private var isIdle: Bool { reportRequest == nil && fetchRequest == nil }

    private func launch(
        _ kind: Kind,
        _ call: @escaping @Sendable (any CrowdService) async throws -> Outcome
    ) -> Request {
        nextRequestID &+= 1
        let id = nextRequestID
        let label = kind.label
        let service = self.service
        let task = Task { [weak self] in
            let outcome: Outcome
            do {
                outcome = try await call(service)
            } catch {
                // Only the type: an error's description may carry a URL, a cell or a token.
                outcome = .failed("\(label) failed (\(type(of: error)))")
            }
            guard let self else { return }
            self.queue.async { self.finish(kind, id: id, outcome) }
        }
        let timeout = scheduler.schedule(after: config.requestTimeout) { [weak self] in
            guard let self else { return }
            self.queue.async { self.finish(kind, id: id, .failed("\(label) timed out")) }
        }
        return Request(id: id, task: task, timeout: timeout)
    }

    private func finish(_ kind: Kind, id: UInt64, _ outcome: Outcome) {
        switch kind {
        case .report:
            guard let request = reportRequest, request.id == id else { return }
            request.cancel()
            reportRequest = nil
        case .fetch:
            guard let request = fetchRequest, request.id == id else { return }
            request.cancel()
            fetchRequest = nil
        }
        switch outcome {
        case .reported:
            countersValue.reportsSent += 1
        case .fetched(let counts):
            countersValue.fetchesDone += 1
            if isStarted { setSnapshot(CrowdSnapshot(counts: counts, updatedAt: clock.now())) }
        case .failed(let description):
            if case .report = kind { countersValue.reportFailures += 1 } else { countersValue.fetchFailures += 1 }
            note(description)
            failureHandler?(description)
        }
        if case .report = kind { scheduleReport() }
        resumeIdleWaitersIfIdle()
    }

    private func setSnapshot(_ snapshot: CrowdSnapshot) {
        guard snapshot != snapshotValue else { return }
        snapshotValue = snapshot
        snapshotHandler?(snapshot)
    }

    private func resumeIdleWaitersIfIdle() {
        guard isIdle, !idleWaiters.isEmpty else { return }
        let waiters = idleWaiters
        idleWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func sync<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return work() }
        return queue.sync(execute: work)
    }

    /// Log lines are fixed strings or error type names; never a cell, a token or a coordinate.
    private func note(_ line: String) {
        Log.crowd.info("\(line, privacy: .public)")
        recentLogLines.append(line)
        if recentLogLines.count > Self.logCapacity {
            recentLogLines.removeFirst(recentLogLines.count - Self.logCapacity)
        }
    }
}
