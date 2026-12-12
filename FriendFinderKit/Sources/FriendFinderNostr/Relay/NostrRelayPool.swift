import Foundation

/// The state of one relay, for diagnostics.
public struct NostrRelayStatus: Sendable, Equatable {
    public let url: URL
    public let isConnected: Bool
    /// The last connection failure or `OK false` reason, if any.
    public let lastError: String?
}

/// What a subscription does with what its relays send.
struct NostrSubscriptionHandlers: Sendable {
    /// Called with each event whose id and signature verify, in arrival order per relay.
    /// Returns whether the event was kept; only kept events move the resubscribe `since`.
    let onEvent: @Sendable (NostrEvent, URL) async -> Bool
    /// Called when a relay has sent every stored event matching the filter.
    let onEOSE: @Sendable (URL) async -> Void
}

enum NostrPublishResult: Sendable, Equatable {
    case accepted(by: URL)
    case rejected(reasons: [String])
}

/// A small client for a fixed set of Nostr relays, written for this project
/// (Bitchat's `NostrRelayManager` is tied to Tor; see docs/PLAN.md, D5).
///
/// - Connects to a relay when something needs it: a publish, a subscription.
/// - After a connection failure, reconnects with Bitchat's backoff policy while
///   subscriptions are open, and re-sends every subscription on the new socket with
///   `since` moved up to the newest kept event minus a small overlap.
/// - A relay that answers `auth-required:` (NIP-42) is skipped for the failure cooldown.
actor NostrRelayPool {
    private struct Relay {
        let url: URL
        var connection: NostrRelayConnectionProtocol?
        /// Bumped on every new socket and on every close, so callbacks from an old socket are ignored.
        var generation = 0
        var isConnected = false
        var lastError: String?
        var lastFailure: Error?
        var reconnectAttempts = 0
        var lastDisconnectedAt: Date?
        var authFailedAt: Date?
        var reconnectTimer: NostrScheduledAction?
    }

    private struct Subscription {
        let id: String
        let filter: NostrFilter
        let handlers: NostrSubscriptionHandlers
        var newestCreatedAt: Int?
        var closedAttempts: [URL: Int] = [:]
        var retryTimers: [URL: NostrScheduledAction] = [:]
    }

    private struct PendingPublish {
        var awaiting: Set<URL>
        var reasons: [String]
        var continuations: [CheckedContinuation<NostrPublishResult, Never>] = []
        var timer: NostrScheduledAction?
    }

    private let relayURLs: [URL]
    private let session: NostrRelaySessionProtocol
    private let scheduler: NostrScheduler
    private let policy: NostrRelayBackoffPolicy
    private let jitterUnit: @Sendable () -> Double

    private var relays: [URL: Relay]
    private var subscriptions: [String: Subscription] = [:]
    private var pendingPublishes: [String: PendingPublish] = [:]
    private var droppedEventCount = 0

    init(
        relayURLs: [URL],
        session: NostrRelaySessionProtocol,
        scheduler: NostrScheduler,
        policy: NostrRelayBackoffPolicy = .default,
        jitterUnit: @escaping @Sendable () -> Double = { Double.random(in: 0...1) }
    ) {
        var unique: [URL] = []
        for url in relayURLs where !unique.contains(url) {
            unique.append(url)
        }
        self.relayURLs = unique
        self.session = session
        self.scheduler = scheduler
        self.policy = policy
        self.jitterUnit = jitterUnit
        self.relays = Dictionary(uniqueKeysWithValues: unique.map { ($0, Relay(url: $0)) })
    }

    // MARK: - Status

    func statuses() -> [NostrRelayStatus] {
        relayURLs.compactMap { url in
            guard let relay = relays[url] else { return nil }
            return NostrRelayStatus(url: url, isConnected: relay.isConnected, lastError: relay.lastError)
        }
    }

    // MARK: - Publish

    /// Sends `event` to every usable relay. Returns as soon as one relay answers
    /// `OK true`, or with every refusal once all have refused, failed or timed out.
    func publish(_ event: NostrEvent, timeout: TimeInterval) async -> NostrPublishResult {
        let frame: String
        do {
            frame = try NostrRequest.event(event).jsonString()
        } catch {
            return .rejected(reasons: ["event could not be encoded"])
        }

        let eventId = event.id
        if pendingPublishes[eventId] == nil {
            var reasons: [String] = []
            var targets: [URL] = []
            for url in relayURLs {
                if isAuthFailed(url) {
                    reasons.append("\(url.relayHost): needs authentication, skipped")
                } else {
                    targets.append(url)
                }
            }
            guard !targets.isEmpty else {
                return .rejected(reasons: reasons)
            }

            var pending = PendingPublish(awaiting: Set(targets), reasons: reasons)
            pending.timer = scheduler.schedule(after: timeout) { [weak self] in
                await self?.publishTimedOut(eventId: eventId, timeout: timeout)
            }
            pendingPublishes[eventId] = pending

            NostrLog.relay.debug(
                "Publishing kind \(event.kind, privacy: .public) to \(targets.count, privacy: .public) relays"
            )
            for url in targets {
                connectIfNeeded(url)
                send(frame, to: url)
            }
        }

        return await withCheckedContinuation { continuation in
            if pendingPublishes[eventId] != nil {
                pendingPublishes[eventId]?.continuations.append(continuation)
            } else {
                continuation.resume(returning: .rejected(reasons: ["publish ended before it started"]))
            }
        }
    }

    private func publishTimedOut(eventId: String, timeout: TimeInterval) {
        guard var pending = pendingPublishes[eventId] else { return }
        let seconds = Int(timeout.rounded())
        for url in relayURLs where pending.awaiting.contains(url) {
            pending.reasons.append("\(url.relayHost): no answer within \(seconds) s")
        }
        pending.awaiting.removeAll()
        pendingPublishes[eventId] = pending
        resolvePublish(eventId: eventId, result: .rejected(reasons: pending.reasons))
    }

    private func resolvePublish(eventId: String, result: NostrPublishResult) {
        guard let pending = pendingPublishes.removeValue(forKey: eventId) else { return }
        pending.timer?.cancel()
        for continuation in pending.continuations {
            continuation.resume(returning: result)
        }
    }

    /// Counts `url` as having refused every publish still waiting on it.
    private func failPendingPublishes(on url: URL, reason: String) {
        for eventId in Array(pendingPublishes.keys) {
            guard var pending = pendingPublishes[eventId], pending.awaiting.contains(url) else { continue }
            pending.awaiting.remove(url)
            pending.reasons.append("\(url.relayHost): \(reason)")
            pendingPublishes[eventId] = pending
            if pending.awaiting.isEmpty {
                resolvePublish(eventId: eventId, result: .rejected(reasons: pending.reasons))
            }
        }
    }

    private func handleOK(eventId: String, success: Bool, reason: String, from url: URL) {
        if !success {
            let shortReason = reason.truncatedForLog()
            relays[url]?.lastError = "OK false: \(shortReason)"
            NostrLog.relay.info(
                "\(url.relayHost, privacy: .public) refused an event: \(shortReason, privacy: .public)"
            )
        }

        if var pending = pendingPublishes[eventId], pending.awaiting.contains(url) {
            if success {
                resolvePublish(eventId: eventId, result: .accepted(by: url))
            } else {
                pending.awaiting.remove(url)
                pending.reasons.append("\(url.relayHost): \(reason.truncatedForLog())")
                pendingPublishes[eventId] = pending
                if pending.awaiting.isEmpty {
                    resolvePublish(eventId: eventId, result: .rejected(reasons: pending.reasons))
                }
            }
        }

        if !success && reason.isAuthRequiredReason {
            markAuthFailed(url)
        }
    }

    // MARK: - Subscriptions

    /// Opens a subscription on every usable relay and keeps it open across reconnects.
    func subscribe(id: String, filter: NostrFilter, handlers: NostrSubscriptionHandlers) {
        if subscriptions[id] != nil {
            unsubscribe(id: id)
        }
        subscriptions[id] = Subscription(id: id, filter: filter, handlers: handlers)
        for url in relayURLs where !isAuthFailed(url) {
            if relays[url]?.connection == nil {
                connect(url) // sends every open subscription, this one included
            } else {
                sendSubscription(id: id, to: url)
            }
        }
    }

    /// Closes a subscription on every connected relay.
    func unsubscribe(id: String) {
        guard let subscription = subscriptions.removeValue(forKey: id) else { return }
        for timer in subscription.retryTimers.values {
            timer.cancel()
        }
        guard let frame = try? NostrRequest.close(id: id).jsonString() else { return }
        for url in relayURLs where relays[url]?.connection != nil {
            send(frame, to: url)
        }
    }

    /// Connects every relay that has no socket and does not need authentication,
    /// without waiting for a pending backoff timer. Used when the caller needs the relays now.
    func connectIdleRelays() {
        for url in relayURLs where !isAuthFailed(url) {
            connectIfNeeded(url)
        }
    }

    private func sendSubscription(id: String, to url: URL) {
        guard let subscription = subscriptions[id] else { return }
        var filter = subscription.filter
        if let newest = subscription.newestCreatedAt {
            filter.since = max(filter.since ?? 0, newest - NostrRelayConfig.resubscribeOverlapSeconds)
        }
        guard let frame = try? NostrRequest.subscribe(id: id, filters: [filter]).jsonString() else { return }
        send(frame, to: url)
    }

    private func handleClosed(subscriptionId: String, reason: String, from url: URL) {
        guard var subscription = subscriptions[subscriptionId] else { return }
        let shortReason = reason.truncatedForLog()
        NostrLog.relay.info(
            "\(url.relayHost, privacy: .public) closed a subscription: \(shortReason, privacy: .public)"
        )
        if reason.isAuthRequiredReason {
            markAuthFailed(url)
            return
        }

        let attempt = (subscription.closedAttempts[url] ?? 0) + 1
        subscription.closedAttempts[url] = attempt
        subscription.retryTimers[url]?.cancel()
        subscription.retryTimers[url] = nil
        if attempt > policy.maxReconnectAttempts {
            NostrLog.relay.error(
                "\(url.relayHost, privacy: .public) keeps closing a subscription; giving up on it there"
            )
        } else {
            let delay = policy.backoffInterval(forAttempt: attempt, jitterUnit: jitterUnit()).jittered
            subscription.retryTimers[url] = scheduler.schedule(after: delay) { [weak self] in
                await self?.retrySubscription(id: subscriptionId, on: url)
            }
        }
        subscriptions[subscriptionId] = subscription
    }

    private func retrySubscription(id: String, on url: URL) {
        guard subscriptions[id] != nil else { return }
        subscriptions[id]?.retryTimers[url] = nil
        guard relays[url]?.connection != nil else { return } // a reconnect re-sends it anyway
        sendSubscription(id: id, to: url)
    }

    // MARK: - Shutdown

    /// Closes every socket, subscription, timer and pending publish.
    /// The pool can be used again afterwards and starts from scratch.
    func shutdown() {
        for subscription in subscriptions.values {
            for timer in subscription.retryTimers.values {
                timer.cancel()
            }
        }
        subscriptions.removeAll()

        for eventId in Array(pendingPublishes.keys) {
            resolvePublish(eventId: eventId, result: .rejected(reasons: ["transport shut down"]))
        }

        for url in relayURLs {
            guard let relay = relays[url] else { continue }
            relay.reconnectTimer?.cancel()
            relay.connection?.cancel(with: .normalClosure, reason: nil)
            var fresh = Relay(url: url)
            fresh.generation = relay.generation + 1
            relays[url] = fresh
        }
    }

    // MARK: - Connections

    private func isAuthFailed(_ url: URL) -> Bool {
        guard let failedAt = relays[url]?.authFailedAt else { return false }
        return scheduler.now().timeIntervalSince(failedAt) < policy.failureCooldownSeconds
    }

    private func connectIfNeeded(_ url: URL) {
        if relays[url]?.connection == nil {
            connect(url)
        }
    }

    private func connect(_ url: URL) {
        guard var relay = relays[url], relay.connection == nil else { return }
        relay.reconnectTimer?.cancel()
        relay.reconnectTimer = nil
        relay.generation += 1
        let generation = relay.generation
        let connection = session.webSocketTask(with: url)
        relay.connection = connection
        relays[url] = relay

        NostrLog.relay.debug("Connecting to \(url.relayHost, privacy: .public)")
        connection.resume()
        startReceiving(on: connection, url: url, generation: generation)
        connection.sendPing { [weak self] error in
            Task { await self?.handlePong(url: url, generation: generation, error: error) }
        }
        for id in subscriptions.keys.sorted() {
            sendSubscription(id: id, to: url)
        }
    }

    private func send(_ frame: String, to url: URL) {
        guard let relay = relays[url], let connection = relay.connection else { return }
        let generation = relay.generation
        connection.send(.string(frame)) { [weak self] error in
            guard let error else { return }
            Task { await self?.handleConnectionFailure(url: url, generation: generation, error: error) }
        }
    }

    private func handlePong(url: URL, generation: Int, error: Error?) {
        guard let relay = relays[url], relay.generation == generation, relay.connection != nil else { return }
        if let error {
            handleConnectionFailure(url: url, generation: generation, error: error)
            return
        }
        relays[url]?.isConnected = true
        relays[url]?.reconnectAttempts = 0
        NostrLog.relay.info("Connected to \(url.relayHost, privacy: .public)")
    }

    private func handleConnectionFailure(url: URL, generation: Int, error: Error) {
        guard var relay = relays[url], relay.generation == generation, let connection = relay.connection else {
            return
        }
        let description = (error as NSError).localizedDescription.truncatedForLog()
        relay.connection = nil
        relay.isConnected = false
        relay.lastError = "connection failed: \(description)"
        relay.lastFailure = error
        relay.reconnectAttempts += 1
        relay.lastDisconnectedAt = scheduler.now()
        relay.generation += 1
        relays[url] = relay
        NostrLog.relay.info(
            "\(url.relayHost, privacy: .public) disconnected (attempt \(relay.reconnectAttempts, privacy: .public)): \(description, privacy: .public)"
        )

        failPendingPublishes(on: url, reason: "connection failed: \(description)")
        scheduleReconnectIfNeeded(url)
        connection.cancel(with: .goingAway, reason: nil)
    }

    private func scheduleReconnectIfNeeded(_ url: URL) {
        guard !subscriptions.isEmpty,
              let relay = relays[url],
              relay.connection == nil,
              relay.reconnectTimer == nil,
              !isAuthFailed(url) else { return }
        if policy.isPermanentlyFailed(
            reconnectAttempts: relay.reconnectAttempts,
            lastError: relay.lastFailure,
            lastDisconnectedAt: relay.lastDisconnectedAt,
            now: scheduler.now()
        ) {
            NostrLog.relay.error(
                "Not reconnecting to \(url.relayHost, privacy: .public) automatically until the next request"
            )
            return
        }
        let attempt = max(1, relay.reconnectAttempts)
        let delay = policy.backoffInterval(forAttempt: attempt, jitterUnit: jitterUnit()).jittered
        relays[url]?.reconnectTimer = scheduler.schedule(after: delay) { [weak self] in
            await self?.reconnectTimerFired(url)
        }
    }

    private func reconnectTimerFired(_ url: URL) {
        relays[url]?.reconnectTimer = nil
        guard !subscriptions.isEmpty, !isAuthFailed(url) else { return }
        connectIfNeeded(url)
    }

    /// Stops using `url` for the failure cooldown: it demands NIP-42 authentication, which we do not do.
    private func markAuthFailed(_ url: URL) {
        guard var relay = relays[url] else { return }
        NostrLog.relay.error("\(url.relayHost, privacy: .public) requires authentication; skipping it")
        let connection = relay.connection
        relay.reconnectTimer?.cancel()
        relay.reconnectTimer = nil
        relay.connection = nil
        relay.isConnected = false
        relay.authFailedAt = scheduler.now()
        relay.lastError = "requires authentication (NIP-42); skipped"
        relay.generation += 1
        relays[url] = relay
        failPendingPublishes(on: url, reason: "requires authentication")
        connection?.cancel(with: .normalClosure, reason: nil)
    }

    // MARK: - Inbound

    private func startReceiving(on connection: NostrRelayConnectionProtocol, url: URL, generation: Int) {
        Task { [weak self] in
            while true {
                let result = await Self.receive(from: connection)
                guard let self else { return }
                switch result {
                case .success(let message):
                    let keepReading = await self.handleFrame(message, from: url, generation: generation)
                    if !keepReading { return }
                case .failure(let error):
                    await self.handleConnectionFailure(url: url, generation: generation, error: error)
                    return
                }
            }
        }
    }

    private static func receive(
        from connection: NostrRelayConnectionProtocol
    ) async -> Result<URLSessionWebSocketTask.Message, Error> {
        await withCheckedContinuation { continuation in
            connection.receive { result in
                continuation.resume(returning: result)
            }
        }
    }

    private func isCurrent(_ url: URL, generation: Int) -> Bool {
        guard let relay = relays[url] else { return false }
        return relay.generation == generation && relay.connection != nil
    }

    /// Handles one frame. Returns whether the socket that delivered it is still in use.
    private func handleFrame(
        _ message: URLSessionWebSocketTask.Message,
        from url: URL,
        generation: Int
    ) async -> Bool {
        guard isCurrent(url, generation: generation) else { return false }
        guard let inbound = NostrInboundMessage(message) else {
            return true
        }

        switch inbound {
        case .event(let subscriptionId, let event):
            guard let subscription = subscriptions[subscriptionId] else { break }
            guard event.isValidSignature() else {
                noteDroppedEvent(from: url, reason: "invalid id or signature")
                break
            }
            let kept = await subscription.handlers.onEvent(event, url)
            if kept, subscriptions[subscriptionId] != nil {
                let nowSeconds = Int(scheduler.now().timeIntervalSince1970)
                let createdAt = min(event.created_at, nowSeconds)
                let newest = subscriptions[subscriptionId]?.newestCreatedAt ?? Int.min
                subscriptions[subscriptionId]?.newestCreatedAt = max(newest, createdAt)
            }

        case .oversizedEvent:
            noteDroppedEvent(from: url, reason: "event too large")

        case .eose(let subscriptionId):
            guard let subscription = subscriptions[subscriptionId] else { break }
            subscriptions[subscriptionId]?.closedAttempts[url] = 0
            await subscription.handlers.onEOSE(url)

        case .ok(let eventId, let success, let reason):
            handleOK(eventId: eventId, success: success, reason: reason, from: url)

        case .closed(let subscriptionId, let reason):
            handleClosed(subscriptionId: subscriptionId, reason: reason, from: url)

        case .notice(let text):
            NostrLog.relay.info(
                "NOTICE from \(url.relayHost, privacy: .public): \(text.truncatedForLog(), privacy: .public)"
            )

        case .auth:
            // A challenge alone is not a demand: many relays send one on connect and
            // still accept unauthenticated events. A refusal says `auth-required:`.
            NostrLog.relay.debug("\(url.relayHost, privacy: .public) sent an AUTH challenge; ignored")
        }

        return isCurrent(url, generation: generation)
    }

    private func noteDroppedEvent(from url: URL, reason: String) {
        droppedEventCount += 1
        NostrLog.relay.info(
            "Dropped an event from \(url.relayHost, privacy: .public): \(reason, privacy: .public) (total \(self.droppedEventCount, privacy: .public))"
        )
    }
}
