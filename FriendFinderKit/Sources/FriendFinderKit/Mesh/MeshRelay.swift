import Foundation
import os

// The flood relay. The rule (TTL clamp and jitter by degree) is Bitchat's
// `RelayController`, unchanged. The glue around it is rewritten from
// bitchat/Services/BLE/BLEService+LinkEventsAndReception.swift
// (`attributeAndHandlePacket`, `dropDuplicatePacketIfNeeded`,
// `scheduleRelayIfNeeded`) and BLEService+OutboundTransport.swift
// (`broadcastPacket` link exclusion) @ 669d5ea, without chat identities:
// a neighbour is the session ID it announced in `hello` on a link.
//
// Differences from Bitchat, because `hello` is unauthenticated (any link can
// claim any session):
// - Sessions only count the degree and name neighbours. Sends never collapse
//   links per session, and a relay skips only the exact links that delivered
//   the frame, not every link that claims the same session.
// - Inbound frames, relays per ingress link and relays per sender each have a
//   token bucket (`MeshConfig`); a session change in `hello` on a bound link is
//   accepted at most once per `minSessionChangeInterval`.

/// A frame that passed the mesh acceptance rules (WIRE_FORMAT §6 rules 1–4).
struct ReceivedFrame: Sendable {
    let frame: MeshFrame
    let link: LinkID
    let receivedAt: Date
}

enum NeighbourChange: Sendable, Equatable {
    /// `hello` received on an open link: the upper layer now sends its latest
    /// position and profile to `.only(link)`.
    case ready(LinkID, SessionID)
    /// A link that was `.ready` closed, or the relay stopped.
    case gone(LinkID)
}

/// Every frame heard on a link adds exactly 1 to `received`, `duplicates` or `dropped`.
struct MeshCounters: Sendable, Equatable {
    /// Frames this phone originated and handed to the link layer, `hello` included.
    var sent = 0
    /// Frames heard that passed rules 1–4, `hello` included.
    var received = 0
    /// Ordinary mesh copies: a frame already accepted (rule 4), or an echo of a frame
    /// this phone sent itself. Not a rejection.
    var duplicates = 0
    /// Relays handed to the link layer for at least one link (cancelled relays and
    /// relays with no link left after excluding the ingress links are not counted).
    var relayed = 0
    /// Accepted frames that `RelayController` would relay but that were not relayed
    /// because their ingress link or their sender was over its relay budget.
    var relayBudgetExceeded = 0
    /// Frames heard and rejected: inbound rate limit, malformed (rule 1), this phone's
    /// session on a frame it never sent (rule 2), stale (rule 3), unknown link,
    /// `hello` with a payload or with a session change that came too soon.
    var dropped = 0
}

/// The distinct sender sessions heard recently: the local "phones around" estimate.
/// Bounded and pruned by the clock: a session not heard for `window` seconds is dropped,
/// and past `capacity` the least recently heard one is evicted. A time in the future by
/// more than `window` (the wall clock went back) also counts as expired.
struct RecentSenderRecord: Sendable {
    static let standardWindow: TimeInterval = 60
    static let standardCapacity = 2048

    let window: TimeInterval
    let capacity: Int
    private var lastHeard: [SessionID: Date] = [:]

    init(window: TimeInterval = Self.standardWindow, capacity: Int = Self.standardCapacity) {
        self.window = window
        self.capacity = max(1, capacity)
    }

    /// Notes that `session` was heard at `now`.
    mutating func record(_ session: SessionID, now: Date) {
        if lastHeard[session] == nil, lastHeard.count >= capacity {
            prune(now: now)
            if lastHeard.count >= capacity,
               let oldest = lastHeard.min(by: { $0.value < $1.value })?.key {
                lastHeard.removeValue(forKey: oldest)
            }
        }
        lastHeard[session] = now
    }

    /// Distinct sessions heard within the last `window` seconds; prunes the rest.
    mutating func count(now: Date) -> Int {
        prune(now: now)
        return lastHeard.count
    }

    mutating func removeAll() {
        lastHeard.removeAll()
    }

    private mutating func prune(now: Date) {
        lastHeard = lastHeard.filter { abs(now.timeIntervalSince($0.value)) <= window }
    }
}

final class MeshRelay: @unchecked Sendable {
    // @unchecked: every mutable property below is touched only on `queue`.

    let sessionID: SessionID

    private let link: LinkLayer
    private let clock: WallClock
    private let config: MeshConfig
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let scheduler: MeshScheduler
    private let deduplicator: MessageDeduplicator

    private struct LinkState {
        /// The session the neighbour announced in `hello`. Counts the degree and
        /// names the neighbour; never used to pick or skip links.
        var session: SessionID?
        /// When `session` last changed, for `MeshConfig.minSessionChangeInterval`.
        var sessionChangedAt: Date?
    }

    private var isRunning = false
    /// Bumped on start and stop, so relay work from an earlier run never fires.
    private var generation: UInt64 = 0
    private var openLinks: [LinkID: LinkState] = [:]
    private var ingress = IngressLinkRegistry()
    private var lastIngressPrune: Date
    private var scheduledRelays = ScheduledRelayStore<MeshMessageID>()
    private var rateLimiter: InboundRateLimiter
    private var relayBudget: RelayBudget
    private var lastSentAtMillis: [MeshFrameType: UInt64] = [:]
    private var counterValues = MeshCounters()
    /// Senders of accepted frames (rules 1-4, `hello` included); never this phone's session.
    private var recentSenders = RecentSenderRecord()
    /// Announcement parts seen, received or sent (rule 4a). Kept across `stop()`, like the
    /// dedup cache.
    private var announcementContent = AnnouncementContentRecord()

    private var frameHandler: (@Sendable (ReceivedFrame) -> Void)?
    private var directDuplicateHandler: (@Sendable (ReceivedFrame) -> Void)?
    private var signalHandler: (@Sendable (LinkID, Int) -> Void)?
    private var neighbourHandler: (@Sendable (NeighbourChange) -> Void)?
    private var availabilityHandler: (@Sendable (LinkLayerAvailability) -> Void)?

    init(
        link: LinkLayer,
        sessionID: SessionID = .random(),
        clock: WallClock = SystemWallClock(),
        scheduler: MeshScheduler? = nil,
        config: MeshConfig = .standard
    ) {
        self.link = link
        self.sessionID = sessionID
        self.clock = clock
        self.config = config
        let queue = DispatchQueue(label: "app.findme.FriendFinderKit.mesh")
        self.queue = queue
        self.scheduler = scheduler ?? DispatchMeshScheduler(queue: queue)
        self.deduplicator = MessageDeduplicator(
            maxAge: config.dedupMaxAge,
            maxCount: config.dedupMaxCount,
            clock: clock
        )
        self.rateLimiter = InboundRateLimiter(
            ratePerSecond: config.inboundFramesPerSecond,
            burst: config.inboundBurst
        )
        self.relayBudget = RelayBudget(config: config)
        self.lastIngressPrune = clock.now()
        queue.setSpecific(key: queueKey, value: 1)

        link.setEventHandler { [weak self] event in
            guard let self else { return }
            self.queue.async { self.handle(event) }
        }
    }

    // MARK: - Public surface (any queue)

    /// Every accepted non-hello frame, exactly once, whatever its group. Called on the mesh queue.
    func setFrameHandler(_ handler: @escaping @Sendable (ReceivedFrame) -> Void) {
        perform { frameHandler = handler }
    }

    /// A group frame that arrived with zero hops and was already seen (rule 4: the same frame
    /// reached this phone first over another link, typically the friend's other BLE role).
    /// Offered so the engine can still learn which link belongs to the friend; never relayed,
    /// never delivered as a frame. Called on the mesh queue.
    func setDirectDuplicateHandler(_ handler: @escaping @Sendable (ReceivedFrame) -> Void) {
        perform { directDuplicateHandler = handler }
    }

    /// A signal strength reading (dBm) of an open link, taken just now. Called on the mesh queue.
    func setSignalHandler(_ handler: @escaping @Sendable (LinkID, Int) -> Void) {
        perform { signalHandler = handler }
    }

    /// The ttl of a frame at its origin: a frame of a group type that arrives with exactly this
    /// ttl was not relayed (a relay sends it on with a smaller one; the ttl is not
    /// authenticated, see `DirectLinkMap`). Precision frames start lower and are not covered.
    var originTTL: UInt8 { config.originTTL }

    /// Asks the link layer to read the signal of these links often.
    func setSignalPriority(_ links: Set<LinkID>) {
        link.setSignalPriority(links)
    }

    /// Called on the mesh queue.
    func setNeighbourHandler(_ handler: @escaping @Sendable (NeighbourChange) -> Void) {
        perform { neighbourHandler = handler }
    }

    /// Called on the mesh queue.
    func setAvailabilityHandler(_ handler: @escaping @Sendable (LinkLayerAvailability) -> Void) {
        perform { availabilityHandler = handler }
    }

    func start() {
        let shouldStart: Bool = perform {
            guard !isRunning else { return false }
            isRunning = true
            generation &+= 1
            return true
        }
        if shouldStart {
            link.start()
        }
    }

    /// Cancels scheduled relays and clears neighbours (`.gone` for each ready link).
    /// The dedup cache is kept. `start()` works again afterwards.
    func stop() {
        let shouldStop: Bool = perform {
            guard isRunning else { return false }
            isRunning = false
            generation &+= 1
            scheduledRelays.cancelAll()
            let readyLinks = openLinks.filter { $0.value.session != nil }.keys.sorted { $0.rawValue < $1.rawValue }
            openLinks.removeAll()
            rateLimiter.removeAll()
            relayBudget.removeAll()
            ingress.removeAll()
            recentSenders.removeAll()
            for id in readyLinks {
                neighbourHandler?(.gone(id))
            }
            return true
        }
        if shouldStop {
            link.stop()
        }
    }

    /// Header for a frame this phone originates: ttl from config, sentAt = now, this session's ID.
    /// `sentAtMillis` is strictly increasing per type: when the clock has not moved, or
    /// went back by less than the 120 s skew window, it is the last value plus 1 ms, so
    /// friends never drop this phone under the replay rule (WIRE_FORMAT §6 rule 6).
    /// After a larger jump back it follows the clock.
    ///
    /// `ttl` replaces the configured origin TTL for a frame that must not travel far (at most
    /// the origin TTL, at least 1).
    func makeHeader(type: MeshFrameType, payloadLength: Int, ttl: UInt8? = nil) -> MeshFrameHeader {
        perform { makeHeaderOnQueue(type: type, payloadLength: payloadLength, ttl: ttl) }
    }

    /// Sends a frame this phone originated. Records it in the dedup cache so an echo is not treated as new.
    /// The target goes to the link layer as given: with `.all` or `.allExcept`, a neighbour
    /// reached over two links gets the frame on both, and drops the second copy as a duplicate.
    ///
    /// An announcement frame also holds its part as seen (rule 4a) until
    /// `announcementValidUntil` (the part's expiry, which the caller knows because it verified
    /// the part), and at least `AnnouncementContentRecord.unverifiedLifetime` from now: every
    /// re-send refreshes it.
    func send(_ frame: MeshFrame, to target: LinkTarget = .all, announcementValidUntil: Date? = nil) {
        perform {
            guard isRunning else {
                Log.mesh.debug("send ignored: mesh stopped")
                return
            }
            guard Int(frame.header.payloadLength) == frame.payload.count else {
                Log.mesh.error("send refused: payloadLength \(frame.header.payloadLength, privacy: .public) != payload \(frame.payload.count, privacy: .public)")
                return
            }
            let size = MeshFrameHeader.encodedSize + frame.payload.count
            guard size <= config.maxFrameSize else {
                Log.mesh.error("send refused: frame of \(size, privacy: .public) bytes exceeds \(self.config.maxFrameSize, privacy: .public)")
                return
            }
            deduplicator.markProcessed(IngressLinkRegistry.messageID(for: frame))
            if let key = AnnouncementContentKey(frame: frame) {
                let now = clock.now()
                let floor = now.addingTimeInterval(AnnouncementContentRecord.unverifiedLifetime)
                announcementContent.hold(key, until: max(floor, announcementValidUntil ?? floor), now: now)
            }
            link.send(frame.encoded(), to: target)
            counterValues.sent += 1
        }
    }

    /// Sends `hello` again on every open link (ttl 0), so neighbours keep counting this
    /// phone in `recentSenderCount()`. The engine calls it every 30 s while this phone is in
    /// no group and so sends nothing else. A repeated `hello` with an unchanged session
    /// changes nothing on the other side but the count.
    func repeatHello() {
        perform {
            guard isRunning else { return }
            for id in openLinks.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                sendHello(on: id)
            }
        }
    }

    /// Holds the announcement part `payload` as seen until `until` (never shortens it). The
    /// engine calls this once the part's signature verified, with the part's expiry: a part
    /// still valid then never comes through again, in any frame, while it is held.
    func holdAnnouncementContent(_ payload: Data, until: Date) {
        holdSignedContent(payload, of: .announcement, until: until)
    }

    /// Holds a signed payload of a frame of `type` (`announcement`, `drop`, `dropPass`) as seen
    /// until `until` (never shortens it). Drop Sync calls this once a drop or a pass verified:
    /// until the drop ends, until the pass expires. Any other `type` is ignored.
    func holdSignedContent(_ payload: Data, of type: MeshFrameType, until: Date) {
        guard let kind = AnnouncementContentKey.Kind(frameType: type) else { return }
        let key = AnnouncementContentKey(payload: payload, kind: kind)
        perform { announcementContent.hold(key, until: until, now: clock.now()) }
    }

    func counters() -> MeshCounters {
        perform { counterValues }
    }

    func neighbours() -> [LinkID: SessionID] {
        perform { openLinks.compactMapValues(\.session) }
    }

    /// Distinct sender sessions of the frames accepted in the last 60 s (any group; relayed
    /// frames count their originator; never this phone). Cleared by `stop()`.
    func recentSenderCount() -> Int {
        perform { recentSenders.count(now: clock.now()) }
    }

    // MARK: - Internal, for tests and diagnostics

    /// Frames whose ingress links are still remembered.
    func ingressRecordCount() -> Int {
        perform { ingress.count }
    }

    /// When the announcement part `payload` stops counting as seen; nil when it is not held.
    func announcementContentExpiry(_ payload: Data, of type: MeshFrameType = .announcement) -> Date? {
        guard let kind = AnnouncementContentKey.Kind(frameType: type) else { return nil }
        let key = AnnouncementContentKey(payload: payload, kind: kind)
        return perform { announcementContent.expiry(of: key, now: clock.now()) }
    }

    /// Announcement parts held as seen (expired ones until the next prune).
    func announcementContentCount() -> Int {
        perform { announcementContent.count }
    }

    /// Number of distinct neighbour sessions on open links (the relay "degree").
    func degree() -> Int {
        perform { currentDegree() }
    }

    /// Returns once every event already queued on the mesh queue has been handled.
    func waitUntilIdle() {
        perform {}
    }

    // MARK: - Queue confinement

    private func perform<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return body()
        }
        return queue.sync(execute: body)
    }

    // MARK: - Link events (mesh queue)

    private func handle(_ event: LinkEvent) {
        switch event {
        case .opened(let id):
            handleOpened(id)
        case .closed(let id):
            handleClosed(id)
        case .received(let data, let id):
            handleReceived(data, from: id)
        case .availabilityChanged(let availability):
            availabilityHandler?(availability)
        case .signal(let id, let rssi, _):
            guard isRunning, openLinks[id] != nil else { return }
            signalHandler?(id, rssi)
        }
    }

    private func handleOpened(_ id: LinkID) {
        guard isRunning, openLinks[id] == nil else { return }
        openLinks[id] = LinkState()
        sendHello(on: id)
    }

    private func handleClosed(_ id: LinkID) {
        guard isRunning, let state = openLinks.removeValue(forKey: id) else { return }
        rateLimiter.remove(id)
        relayBudget.remove(id)
        if state.session != nil {
            neighbourHandler?(.gone(id))
        }
    }

    private func sendHello(on id: LinkID) {
        var header = makeHeaderOnQueue(type: .hello, payloadLength: 0, ttl: nil)
        header.ttl = 0
        link.send(MeshFrame(header: header, payload: Data()).encoded(), to: .only(id))
        counterValues.sent += 1
    }

    private func handleReceived(_ data: Data, from id: LinkID) {
        guard isRunning else { return }
        guard openLinks[id] != nil else {
            drop("link not open", link: id)
            return
        }
        let now = clock.now()
        guard rateLimiter.allow(id, now: now) else {
            drop("rate limited", link: id)
            return
        }

        // Rule 1: decodes, version 1, flags 0, known type, size <= 180.
        let frame: MeshFrame
        do {
            frame = try MeshFrame(decoding: data)
        } catch {
            drop("malformed (\(error))", link: id)
            return
        }
        // Rule 2: not our own session. An echo of a frame this phone sent is an
        // ordinary mesh copy; any other frame claiming our session is a rejection.
        guard frame.header.senderID != sessionID else {
            if deduplicator.contains(IngressLinkRegistry.messageID(for: frame)) {
                counterValues.duplicates += 1
            } else {
                drop("own session on a frame this phone never sent", link: id)
            }
            return
        }
        // Rule 3: |sentAt - now| <= 120 s.
        guard isFresh(frame.header.sentAtMillis, now: now) else {
            drop("sentAt outside skew window", link: id)
            return
        }

        if frame.header.type == .hello {
            handleHello(frame, on: id, now: now)
            return
        }

        // Rule 4: not a duplicate.
        let messageID = IngressLinkRegistry.messageID(for: frame)
        let neighbour = openLinks[id]?.session ?? frame.header.senderID
        pruneIngressIfNeeded(now: now)
        let priorIngressPeers = ingress.allPeerIDs(forMessageID: messageID)
        ingress.recordIfNew(
            messageID: messageID,
            link: id,
            peerID: neighbour,
            now: now,
            lifetime: config.ingressRecordLifetime
        )

        if deduplicator.isDuplicate(messageID) {
            counterValues.duplicates += 1
            if frame.header.type.isGroupFrame, frame.header.ttl == config.originTTL {
                directDuplicateHandler?(ReceivedFrame(frame: frame, link: id, receivedAt: now))
            }
            // Broadcast duplicate suppression (Bitchat): a distinct neighbour already
            // relayed this frame while our relay waits in its jitter window.
            let degree = currentDegree()
            if config.cancelsRelayOnDuplicate,
               !priorIngressPeers.contains(neighbour),
               degree > config.cancelRelayOnDuplicateAboveDegree,
               scheduledRelays.cancel(messageID: messageID) {
                Log.mesh.debug("relay cancelled (duplicate) type=\(frame.header.type.rawValue, privacy: .public) deg=\(degree, privacy: .public)")
            }
            return
        }
        // Rule 4a. Announcement parts, drops and DJ passes are signed, so any phone may send
        // the same one again in a fresh frame (WIRE_FORMAT §2, §19). One already seen, in
        // whatever frame, is a duplicate: not delivered and not relayed, so re-sends never
        // flood the mesh again. A new one counts as seen for `unverifiedLifetime`; its owner
        // extends that once it verified (`holdAnnouncementContent`, `holdSignedContent`):
        // the engine to the part's expiry, Drop Sync to the end of the drop or of the pass.
        if let key = AnnouncementContentKey(frame: frame) {
            if announcementContent.contains(key, now: now) {
                counterValues.duplicates += 1
                return
            }
            announcementContent.hold(
                key,
                until: now.addingTimeInterval(AnnouncementContentRecord.unverifiedLifetime),
                now: now
            )
        }

        counterValues.received += 1
        recentSenders.record(frame.header.senderID, now: now)
        frameHandler?(ReceivedFrame(frame: frame, link: id, receivedAt: now))
        scheduleRelayIfNeeded(frame, messageID: messageID, ingressLink: id, now: now)
    }

    private func handleHello(_ frame: MeshFrame, on id: LinkID, now: Date) {
        guard frame.payload.isEmpty, var state = openLinks[id] else {
            drop("hello with a payload", link: id)
            return
        }
        let session = frame.header.senderID
        guard state.session != session else {
            counterValues.received += 1
            recentSenders.record(session, now: now)
            return
        }
        if state.session != nil, let changedAt = state.sessionChangedAt {
            let elapsed = now.timeIntervalSince(changedAt)
            // A negative interval means the wall clock went back: accept, restart the window.
            if elapsed >= 0, elapsed < config.minSessionChangeInterval {
                drop("hello session change too soon", link: id)
                return
            }
        }
        counterValues.received += 1
        recentSenders.record(session, now: now)
        state.session = session
        state.sessionChangedAt = now
        openLinks[id] = state
        neighbourHandler?(.ready(id, session))
    }

    // MARK: - Relay (mesh queue)

    private func scheduleRelayIfNeeded(_ frame: MeshFrame, messageID: MeshMessageID, ingressLink: LinkID, now: Date) {
        let degree = currentDegree()
        let decision = RelayController.decide(
            ttl: frame.header.ttl,
            senderIsSelf: frame.header.senderID == sessionID,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            // Drop Sync clock exchanges are link-local, whatever ttl a sender claims.
            isRequestSync: frame.header.type == .timeSync,
            // Drops and DJ passes are time-critical: the TTL headroom of urgent posts.
            isUrgentBoardPost: frame.header.type == .drop || frame.header.type == .dropPass,
            degree: degree,
            highDegreeThreshold: config.highDegreeThreshold,
            config: config
        )
        guard decision.shouldRelay else {
            Log.mesh.debug("relay drop type=\(frame.header.type.rawValue, privacy: .public) ttl=\(frame.header.ttl, privacy: .public) deg=\(degree, privacy: .public)")
            return
        }
        guard relayBudget.allow(link: ingressLink, sender: frame.header.senderID, now: now) else {
            counterValues.relayBudgetExceeded += 1
            Log.mesh.debug("relay skipped: over budget type=\(frame.header.type.rawValue, privacy: .public)")
            return
        }

        let relayFrame: MeshFrame = {
            var copy = frame
            copy.header.ttl = decision.newTTL
            return copy
        }()
        let scheduledGeneration = generation
        let work = scheduler.schedule(after: Double(decision.delayMs) / 1_000) { [weak self] in
            guard let self else { return }
            self.perform {
                self.fireRelay(relayFrame, messageID: messageID, generation: scheduledGeneration)
            }
        }
        scheduledRelays.schedule(work, messageID: messageID)
        scheduledRelays.removeAllIfOverCapacity(config.maxScheduledRelays)
    }

    private func fireRelay(_ frame: MeshFrame, messageID: MeshMessageID, generation scheduledGeneration: UInt64) {
        guard isRunning, scheduledGeneration == generation,
              scheduledRelays.remove(messageID: messageID) != nil else { return }

        // Never back on a link that delivered the frame. Other links to the same
        // claimed session still get it: a session claim is not proof of identity.
        let open = Set(openLinks.keys)
        let excluded = open.intersection(ingress.allLinks(forMessageID: messageID))
        let selected = open.subtracting(excluded)
        guard let first = selected.first else { return }

        let target: LinkTarget = selected.count == 1 ? .only(first) : .allExcept(excluded)
        link.send(frame.encoded(), to: target)
        counterValues.relayed += 1
    }

    // MARK: - Helpers (mesh queue)

    private func currentDegree() -> Int {
        Set(openLinks.values.compactMap(\.session)).count
    }

    private func makeHeaderOnQueue(type: MeshFrameType, payloadLength: Int, ttl: UInt8?) -> MeshFrameHeader {
        precondition((0...Int(UInt16.max)).contains(payloadLength), "payload length out of range")
        var millis = Self.millis(clock.now())
        // Keep sentAt strictly increasing per type: bump when the clock has not moved,
        // or moved back by less than the skew window. Follow a larger jump back.
        if let last = lastSentAtMillis[type], millis <= last, last - millis < config.maxTimestampSkewMillis {
            millis = last + 1
        }
        lastSentAtMillis[type] = millis
        return MeshFrameHeader(
            type: type,
            ttl: ttl.map { min(max($0, 1), config.originTTL) } ?? config.originTTL,
            sentAtMillis: millis,
            payloadLength: UInt16(payloadLength),
            senderID: sessionID
        )
    }

    private func isFresh(_ sentAtMillis: UInt64, now: Date) -> Bool {
        let nowMillis = Self.millis(now)
        let skew = sentAtMillis > nowMillis ? sentAtMillis - nowMillis : nowMillis - sentAtMillis
        return skew <= config.maxTimestampSkewMillis
    }

    /// Prunes once per record lifetime, and at once when the wall clock went back
    /// past the last prune, so pruning never stalls until the clock catches up.
    private func pruneIngressIfNeeded(now: Date) {
        let elapsed = now.timeIntervalSince(lastIngressPrune)
        guard elapsed > config.ingressRecordLifetime || elapsed < 0 else { return }
        ingress.prune(before: now.addingTimeInterval(-config.ingressRecordLifetime), now: now)
        lastIngressPrune = now
    }

    private func drop(_ reason: String, link id: LinkID) {
        counterValues.dropped += 1
        Log.mesh.debug("drop: \(reason, privacy: .public) link=\(id.rawValue, privacy: .private)")
    }

    private static func millis(_ date: Date) -> UInt64 {
        UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded(.down)))
    }
}
