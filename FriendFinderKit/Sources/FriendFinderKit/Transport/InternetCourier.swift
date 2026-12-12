import Foundation

/// Carries group frames over the internet through the host app's `InternetTransport`:
/// publishes this phone's own frames, uploads frames heard over Bluetooth as a bridge, and
/// polls for its group's frames. Treats every payload as opaque; never decrypts.
///
/// The bridge goes one way only, Bluetooth to internet (docs/DECISIONS.md 15). A frame this
/// courier fetched is in its dedup cache, so offering it back for bridging is refused.
///
/// The cadence of own publishes is the caller's decision: `publishOwn` uploads whatever it
/// is given, within the in-flight and reachability limits.
///
/// Concurrency: one private serial queue owns every mutable property. `start`, `stop`,
/// `setGroup`, the handler setters and `status` enter it synchronously (inline when already
/// on it, so a handler may call them); `publishOwn` and `offerForBridge` enter it with
/// `async` and never wait. Transport calls run in `Task`s that hop back onto the queue with
/// their result. Both handlers are invoked on the queue; they should only hop elsewhere.
final class InternetCourier: @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable or thread-safe.

    typealias PacketHandler = @Sendable (MeshFrame, Source, Date) -> Void
    typealias StatusHandler = @Sendable (InternetCourierStatus) -> Void

    private enum RequestKind {
        case fetch(GroupTag)
        case ownPublish
        case bridgeUpload

        /// Used in log lines and `lastError`; never carries data.
        var label: String {
            switch self {
            case .fetch: return "fetch"
            case .ownPublish: return "publish"
            case .bridgeUpload: return "bridge upload"
            }
        }
    }

    private enum Outcome: Sendable {
        case uploaded
        case fetched([Data])
        case failed(String)
    }

    private struct Request {
        let kind: RequestKind
        let task: Task<Void, Never>
        let timeout: MeshScheduledWork

        func cancel() {
            task.cancel()
            timeout.cancel()
        }
    }

    private static let logCapacity = 64

    private let transport: any InternetTransport
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let config: InternetCourierConfig
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.internet")
    private let queueKey = DispatchSpecificKey<Void>()
    private let fetchTick: RepeatingTick

    // MARK: Queue-confined state

    private var isStarted = false
    private var group: GroupTag?
    private var newestSentAt: Date?
    private var seen: BoundedCache<MeshMessageID, Void>
    private var bridgePolicy: BridgePolicy
    private var requests: [UInt64: Request] = [:]
    private var nextRequestID: UInt64 = 0
    private var fetchRequestID: UInt64?
    private var ownInFlight = 0
    private var bridgeInFlight = 0
    private var statusValue = InternetCourierStatus()
    private var consecutiveFailures = 0
    private var lastUnreachableAttemptAt: Date?
    private var silenceWork: MeshScheduledWork?
    private var packetHandler: PacketHandler?
    private var statusHandler: StatusHandler?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var recentLogLines: [String] = []

    init(
        transport: any InternetTransport,
        clock: WallClock,
        scheduler: MeshScheduler,
        config: InternetCourierConfig = .standard
    ) {
        self.transport = transport
        self.clock = clock
        self.scheduler = scheduler
        self.config = config
        self.fetchTick = RepeatingTick(scheduler: scheduler)
        self.seen = BoundedCache(capacity: max(1, config.dedupCapacity), ttl: config.dedupTTL)
        self.bridgePolicy = BridgePolicy(config: config)
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        fetchTick.cancel()
        silenceWork?.cancel()
        for request in requests.values { request.cancel() }
        for waiter in idleWaiters { waiter.resume() }
    }

    func start() {
        sync {
            guard !isStarted else { return }
            isStarted = true
            note("started")
            restartFetching()
        }
    }

    func stop() {
        sync {
            guard isStarted else { return }
            isStarted = false
            fetchTick.cancel()
            for request in requests.values { request.cancel() }
            requests.removeAll()
            fetchRequestID = nil
            ownInFlight = 0
            bridgeInFlight = 0
            silenceWork?.cancel()
            silenceWork = nil
            note("stopped")
            resumeIdleWaitersIfIdle()
        }
    }

    func setGroup(_ tag: GroupTag?) {
        sync {
            guard tag != group else { return }
            group = tag
            if let id = fetchRequestID, let request = requests.removeValue(forKey: id) {
                request.cancel()
            }
            fetchRequestID = nil
            seen.removeAll()
            newestSentAt = nil
            note(tag == nil ? "group cleared" : "group changed")
            restartFetching()
            resumeIdleWaitersIfIdle()
        }
    }

    func publishOwn(_ frame: MeshFrame) {
        queue.async { [self] in handlePublishOwn(frame) }
    }

    func offerForBridge(_ frame: MeshFrame) {
        queue.async { [self] in handleBridgeOffer(frame) }
    }

    func setPacketHandler(_ handler: @escaping PacketHandler) {
        sync { packetHandler = handler }
    }

    func setStatusHandler(_ handler: @escaping StatusHandler) {
        sync { statusHandler = handler }
    }

    func status() -> InternetCourierStatus {
        sync { statusValue }
    }

    func waitUntilIdle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if requests.isEmpty { continuation.resume() } else { idleWaiters.append(continuation) }
            }
        }
    }

    func recentLog() -> [String] {
        sync { recentLogLines }
    }

    private func handlePublishOwn(_ frame: MeshFrame) {
        guard isStarted, frame.header.type != .hello, let tag = frame.groupTag else {
            statusValue.counters.dropped += 1
            return
        }
        let now = clock.now()
        _ = seen.containsOrInsert(IngressLinkRegistry.messageID(for: frame), value: (), nowSeconds: now.timeIntervalSinceReferenceDate)
        guard ownInFlight < config.maxOwnPublishesInFlight, mayAttemptUpload(now: now) else {
            statusValue.counters.dropped += 1
            return
        }
        noteUploadAttempt(now: now)
        ownInFlight += 1
        upload(InternetPacket.encode(frame: frame, bridged: false), group: tag, kind: .ownPublish)
    }

    private func handleBridgeOffer(_ frame: MeshFrame) {
        guard frame.header.type != .hello else { return }
        guard isStarted, let tag = frame.groupTag else {
            statusValue.counters.dropped += 1
            return
        }
        let now = clock.now()
        if seen.containsOrInsert(IngressLinkRegistry.messageID(for: frame), value: (), nowSeconds: now.timeIntervalSinceReferenceDate) {
            statusValue.counters.duplicates += 1
            return
        }
        guard bridgeInFlight < config.maxBridgeUploadsInFlight,
              mayAttemptUpload(now: now),
              bridgePolicy.admit(frame, tag: tag, now: now) == .allow else {
            statusValue.counters.dropped += 1
            return
        }
        noteUploadAttempt(now: now)
        bridgeInFlight += 1
        upload(InternetPacket.encode(frame: frame, bridged: true), group: tag, kind: .bridgeUpload)
    }

    private func mayAttemptUpload(now: Date) -> Bool {
        guard statusValue.reachability == .unreachable, let last = lastUnreachableAttemptAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed < 0 || elapsed >= config.unreachableRetryInterval
    }

    private func noteUploadAttempt(now: Date) {
        if statusValue.reachability == .unreachable { lastUnreachableAttemptAt = now }
    }

    private func upload(_ packet: Data, group tag: GroupTag, kind: RequestKind) {
        launch(kind) { transport in
            try await transport.publish(packet, group: tag)
            return .uploaded
        }
    }

    private func restartFetching() {
        guard isStarted, group != nil else {
            fetchTick.cancel()
            return
        }
        fetchTick.start(interval: config.fetchInterval) { [weak self] in
            guard let self else { return }
            self.queue.async { self.fetchIfIdle() }
        }
        fetchIfIdle()
    }

    private func fetchIfIdle() {
        guard isStarted, let tag = group, fetchRequestID == nil else { return }
        let since = fetchSince(now: clock.now())
        fetchRequestID = launch(.fetch(tag)) { transport in
            .fetched(try await transport.fetch(group: tag, since: since))
        }
    }

    private func fetchSince(now: Date) -> Date {
        let earliest = now.addingTimeInterval(-config.fetchLookback)
        guard let newestSentAt else { return earliest }
        let latest = now.addingTimeInterval(-config.fetchOverlap)
        return max(earliest, min(newestSentAt.addingTimeInterval(-config.fetchOverlap), latest))
    }

    private func handleFetched(_ packets: [Data], tag: GroupTag, now: Date) {
        for (index, packet) in packets.enumerated() {
            guard isStarted, group == tag else { return }
            guard index < config.maxPacketsPerFetch else {
                statusValue.counters.dropped += packets.count - index
                return
            }
            guard let (frame, bridged) = try? InternetPacket.decode(packet), frame.groupTag == tag else {
                statusValue.counters.dropped += 1
                continue
            }
            let sentAt = frame.header.sentAt
            guard now.timeIntervalSince(sentAt) <= config.maxPacketAge else {
                statusValue.counters.dropped += 1
                continue
            }
            newestSentAt = max(newestSentAt ?? sentAt, sentAt)
            if seen.containsOrInsert(IngressLinkRegistry.messageID(for: frame), value: (), nowSeconds: now.timeIntervalSinceReferenceDate) {
                statusValue.counters.duplicates += 1
                continue
            }
            statusValue.counters.fetched += 1
            statusValue.lastPacketAt = now
            packetHandler?(frame, bridged ? .bridge : .internet, now)
        }
    }

    @discardableResult
    private func launch(
        _ kind: RequestKind,
        _ call: @escaping @Sendable (any InternetTransport) async throws -> Outcome
    ) -> UInt64 {
        nextRequestID &+= 1
        let id = nextRequestID
        let label = kind.label
        let transport = self.transport
        armSilenceCheck()
        let task = Task { [weak self] in
            let outcome: Outcome
            do {
                outcome = try await call(transport)
            } catch {
                outcome = .failed("\(label) failed (\(type(of: error)))")
            }
            guard let self else { return }
            self.queue.async { self.finish(id, outcome) }
        }
        let timeout = scheduler.schedule(after: config.requestTimeout) { [weak self] in
            guard let self else { return }
            self.queue.async { self.timeOut(id) }
        }
        requests[id] = Request(kind: kind, task: task, timeout: timeout)
        return id
    }

    private func finish(_ id: UInt64, _ outcome: Outcome) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        releaseSlot(of: request.kind)
        let now = clock.now()
        switch outcome {
        case .uploaded:
            statusValue.lastPublishAt = now
            if case .bridgeUpload = request.kind {
                statusValue.counters.bridged += 1
            } else {
                statusValue.counters.published += 1
            }
            recordSuccess(now: now)
        case .fetched(let packets):
            statusValue.lastFetchAt = now
            recordSuccess(now: now)
            if case .fetch(let tag) = request.kind {
                handleFetched(packets, tag: tag, now: now)
            }
        case .failed(let description):
            recordFailure(description, now: now)
        }
        resumeIdleWaitersIfIdle()
    }

    private func timeOut(_ id: UInt64) {
        guard let request = requests.removeValue(forKey: id) else { return }
        request.cancel()
        releaseSlot(of: request.kind)
        recordFailure("\(request.kind.label) timed out", now: clock.now())
        resumeIdleWaitersIfIdle()
    }

    private func releaseSlot(of kind: RequestKind) {
        switch kind {
        case .fetch: fetchRequestID = nil
        case .ownPublish: ownInFlight -= 1
        case .bridgeUpload: bridgeInFlight -= 1
        }
    }

    private func resumeIdleWaitersIfIdle() {
        guard requests.isEmpty, !idleWaiters.isEmpty else { return }
        let waiters = idleWaiters
        idleWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func recordSuccess(now: Date) {
        consecutiveFailures = 0
        silenceWork?.cancel()
        silenceWork = nil
        lastUnreachableAttemptAt = nil
        setReachability(.reachable, now: now, reason: "internet reachable")
    }

    private func recordFailure(_ description: String, now: Date) {
        statusValue.counters.failures += 1
        statusValue.lastError = description
        consecutiveFailures += 1
        note(description)
        if consecutiveFailures >= config.unreachableAfterFailures {
            setReachability(.unreachable, now: now, reason: "internet unreachable after \(consecutiveFailures) failures in a row")
        }
    }

    private func armSilenceCheck() {
        guard silenceWork == nil, statusValue.reachability != .unreachable else { return }
        silenceWork = scheduler.schedule(after: config.unreachableAfterSilence) { [weak self] in
            guard let self else { return }
            self.queue.async { self.silenceCheckFired() }
        }
    }

    private func silenceCheckFired() {
        guard silenceWork != nil else { return }
        silenceWork = nil
        guard isStarted, !requests.isEmpty || consecutiveFailures > 0 else { return }
        let seconds = Int(config.unreachableAfterSilence)
        setReachability(.unreachable, now: clock.now(), reason: "internet unreachable: no success for \(seconds) s")
    }

    private func setReachability(_ reachability: InternetReachability, now: Date, reason: String) {
        guard statusValue.reachability != reachability else { return }
        statusValue.reachability = reachability
        if reachability == .unreachable { lastUnreachableAttemptAt = now }
        note(reason)
        statusHandler?(statusValue)
    }

    private func sync<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return work() }
        return queue.sync(execute: work)
    }

    private func note(_ line: String) {
        Log.transport.info("\(line, privacy: .public)")
        recentLogLines.append(line)
        if recentLogLines.count > Self.logCapacity {
            recentLogLines.removeFirst(recentLogLines.count - Self.logCapacity)
        }
    }
}
