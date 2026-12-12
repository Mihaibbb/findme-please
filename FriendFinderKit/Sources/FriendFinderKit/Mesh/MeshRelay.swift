import Foundation
import os

// The flood relay. The rule (TTL clamp and jitter by degree) is Bitchat's
// `RelayController`, unchanged. The glue around it is rewritten from
// bitchat/Services/BLE/BLEService+LinkEventsAndReception.swift
// (`attributeAndHandlePacket`, `dropDuplicatePacketIfNeeded`,
// `scheduleRelayIfNeeded`) and BLEService+OutboundTransport.swift
// (`broadcastPacket` link exclusion) @ 669d5ea, without chat identities:
// a neighbour is the session ID it announced in `hello` on a link.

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

/// Every frame heard on a link adds exactly 1 to either `received` or `dropped`.
struct MeshCounters: Sendable, Equatable {
    /// Frames this phone originated and handed to the link layer, `hello` included.
    var sent = 0
    /// Frames heard that passed rules 1–4, `hello` included.
    var received = 0
    /// Relays handed to the link layer (cancelled or pointless relays are not counted).
    var relayed = 0
    /// Frames heard and rejected: rate limit, malformed, own, stale, duplicate, unknown link.
    var dropped = 0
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
        var role: LinkRole?
        var session: SessionID?
        /// Increases each time a link learns its session; the most recent wins ties.
        var boundOrder: UInt64 = 0
    }

    private var isRunning = false
    /// Bumped on start and stop, so relay work from an earlier run never fires.
    private var generation: UInt64 = 0
    private var openLinks: [LinkID: LinkState] = [:]
    private var bindCounter: UInt64 = 0
    private var ingress = IngressLinkRegistry()
    private var lastIngressPrune: Date
    private var scheduledRelays = ScheduledRelayStore()
    private var rateLimiter: InboundRateLimiter
    private var lastSentAtMillis: [MeshFrameType: UInt64] = [:]
    private var counterValues = MeshCounters()

    private var frameHandler: (@Sendable (ReceivedFrame) -> Void)?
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
            ingress.removeAll()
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
    /// `sentAtMillis` is strictly increasing per type (bumped by 1 ms when the clock has not moved).
    func makeHeader(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader {
        perform { makeHeaderOnQueue(type: type, payloadLength: payloadLength) }
    }

    /// Sends a frame this phone originated. Records it in the dedup cache so an echo is not treated as new.
    /// With `.all` or `.allExcept`, a neighbour reached over two links gets the frame on one of them.
    func send(_ frame: MeshFrame, to target: LinkTarget = .all) {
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

            let resolved: LinkTarget
            switch target {
            case .only:
                resolved = target
            case .all:
                resolved = broadcastTarget(excluding: [])
            case .allExcept(let excluded):
                resolved = broadcastTarget(excluding: excluded)
            }
            link.send(frame.encoded(), to: resolved)
            counterValues.sent += 1
        }
    }

    func counters() -> MeshCounters {
        perform { counterValues }
    }

    func neighbours() -> [LinkID: SessionID] {
        perform { openLinks.compactMapValues(\.session) }
    }

    // MARK: - Internal, for tests and diagnostics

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
        }
    }

    private func handleOpened(_ id: LinkID) {
        guard isRunning, openLinks[id] == nil else { return }
        let role = link.links().first { $0.id == id }?.role
        openLinks[id] = LinkState(role: role)
        sendHello(on: id)
    }

    private func handleClosed(_ id: LinkID) {
        guard isRunning, let state = openLinks.removeValue(forKey: id) else { return }
        rateLimiter.remove(id)
        if state.session != nil {
            neighbourHandler?(.gone(id))
        }
    }

    private func sendHello(on id: LinkID) {
        var header = makeHeaderOnQueue(type: .hello, payloadLength: 0)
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
        // Rule 2: not our own session.
        guard frame.header.senderID != sessionID else {
            drop("own frame", link: id)
            return
        }
        // Rule 3: |sentAt - now| <= 120 s.
        guard isFresh(frame.header.sentAtMillis, now: now) else {
            drop("sentAt outside skew window", link: id)
            return
        }

        if frame.header.type == .hello {
            handleHello(frame, on: id)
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
            counterValues.dropped += 1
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

        counterValues.received += 1
        frameHandler?(ReceivedFrame(frame: frame, link: id, receivedAt: now))
        scheduleRelayIfNeeded(frame, messageID: messageID)
    }

    private func handleHello(_ frame: MeshFrame, on id: LinkID) {
        guard frame.payload.isEmpty, var state = openLinks[id] else {
            drop("hello with a payload", link: id)
            return
        }
        counterValues.received += 1
        let session = frame.header.senderID
        guard state.session != session else { return }
        bindCounter &+= 1
        state.session = session
        state.boundOrder = bindCounter
        openLinks[id] = state
        neighbourHandler?(.ready(id, session))
    }

    // MARK: - Relay (mesh queue)

    private func scheduleRelayIfNeeded(_ frame: MeshFrame, messageID: String) {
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
            degree: degree,
            highDegreeThreshold: config.highDegreeThreshold,
            config: config
        )
        guard decision.shouldRelay else {
            Log.mesh.debug("relay drop type=\(frame.header.type.rawValue, privacy: .public) ttl=\(frame.header.ttl, privacy: .public) deg=\(degree, privacy: .public)")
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

    private func fireRelay(_ frame: MeshFrame, messageID: String, generation scheduledGeneration: UInt64) {
        guard isRunning, scheduledGeneration == generation,
              scheduledRelays.remove(messageID: messageID) != nil else { return }

        // Never back on a link that delivered the frame, nor on any link to a
        // neighbour that delivered it.
        var excluded = ingress.allLinks(forMessageID: messageID)
        for peer in ingress.allPeerIDs(forMessageID: messageID) {
            excluded.formUnion(openLinks.filter { $0.value.session == peer }.keys)
        }
        let selected = broadcastLinks(excluding: excluded)
        guard !selected.isEmpty else { return }

        let target: LinkTarget
        if selected.count == 1, let only = selected.first {
            target = .only(only)
        } else {
            target = .allExcept(Set(openLinks.keys).subtracting(selected))
        }
        link.send(frame.encoded(), to: target)
        counterValues.relayed += 1
    }

    /// Open links not in `excluded`, keeping one link per neighbour session
    /// (Bitchat `BLEFanoutSelector.collapseDuplicateLinksPerPeer`): prefer the link
    /// where this phone is central, then the most recently bound one. Links
    /// whose neighbour has not said `hello` yet all stay.
    private func broadcastLinks(excluding excluded: Set<LinkID>) -> Set<LinkID> {
        var selected = Set<LinkID>()
        var preferred: [SessionID: (id: LinkID, state: LinkState)] = [:]
        for (id, state) in openLinks where !excluded.contains(id) {
            guard let session = state.session else {
                selected.insert(id)
                continue
            }
            if let current = preferred[session], !isPreferred(state, over: current.state) {
                continue
            }
            preferred[session] = (id, state)
        }
        selected.formUnion(preferred.values.map(\.id))
        return selected
    }

    private func isPreferred(_ candidate: LinkState, over current: LinkState) -> Bool {
        let candidateIsCentral = candidate.role == .central
        let currentIsCentral = current.role == .central
        if candidateIsCentral != currentIsCentral {
            return candidateIsCentral
        }
        return candidate.boundOrder > current.boundOrder
    }

    /// A target for a frame this phone originates: the caller's exclusions plus
    /// the duplicate links that `broadcastLinks` collapses.
    private func broadcastTarget(excluding excluded: Set<LinkID>) -> LinkTarget {
        let candidates = Set(openLinks.keys).subtracting(excluded)
        let duplicates = candidates.subtracting(broadcastLinks(excluding: excluded))
        let allExcluded = excluded.union(duplicates)
        return allExcluded.isEmpty ? .all : .allExcept(allExcluded)
    }

    // MARK: - Helpers (mesh queue)

    private func currentDegree() -> Int {
        Set(openLinks.values.compactMap(\.session)).count
    }

    private func makeHeaderOnQueue(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader {
        precondition((0...Int(UInt16.max)).contains(payloadLength), "payload length out of range")
        var millis = Self.millis(clock.now())
        // Keep (sender, sentAt, type) distinct for back-to-back frames: bump when the
        // clock has not moved, or moved back by less than a second.
        if let last = lastSentAtMillis[type], millis <= last, last - millis < 1_000 {
            millis = last + 1
        }
        lastSentAtMillis[type] = millis
        return MeshFrameHeader(
            type: type,
            ttl: config.originTTL,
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

    private func pruneIngressIfNeeded(now: Date) {
        guard now.timeIntervalSince(lastIngressPrune) > config.ingressRecordLifetime else { return }
        ingress.prune(before: now.addingTimeInterval(-config.ingressRecordLifetime))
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
