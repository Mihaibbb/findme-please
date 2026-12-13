import CryptoKit
import Foundation

/// What the hub needs from the mesh: `MeshRelay` in the app, a recorder in tests.
protocol DropFrameSender: AnyObject, Sendable {
    func makeDropHeader(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader
    func sendDropFrame(_ frame: MeshFrame, to target: LinkTarget)
    /// Holds the content key of a verified drop or pass until `until` (WIRE_FORMAT §6 rule 4a).
    func holdSignedContent(_ payload: Data, of type: MeshFrameType, until: Date)
    /// Neighbours this phone has right now (distinct sessions on open links).
    func neighbourCount() -> Int
}

extension MeshRelay: DropFrameSender {
    func makeDropHeader(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader {
        makeHeader(type: type, payloadLength: payloadLength, ttl: nil)
    }

    func neighbourCount() -> Int { degree() }

    func sendDropFrame(_ frame: MeshFrame, to target: LinkTarget) {
        send(frame, to: target, announcementValidUntil: nil)
    }
}

/// Everything Drop Sync keeps: the drops still to fire, the DJ passes heard, this phone's own
/// DJ code, and the clock correction. All state is confined to `queue`. See WIRE_FORMAT §19.
///
/// Mesh time: every time on the wire, and every time kept here, is "mesh time", this phone's
/// wall clock plus the offset of `ClockSyncEstimator` (see ClockSync.swift). What the hub
/// publishes (`upcomingDrops`) and takes (`sendDrop(fireAt:)`) is in this phone's own clock,
/// so the host app arms its timers on the wall clock as usual; when the offset moves, the list
/// is published again with the times moved.
///
/// Receiving: the mesh has already relayed the frame (rules 1 to 4a). A pass is kept when the
/// organizer key verifies it and it has not expired. A drop is kept when it is not late
/// (`DropRules.lateGrace` after `fireAt`), not too far ahead, its signature verifies (organizer
/// key, or the key of a pass held that covers `fireAt`) and it keeps `DropRules.minimumGap`
/// from every drop held. A pass-signed drop whose pass has not arrived yet waits for it until
/// it would be late.
///
/// Sending: the drop (after its pass, when signed by a DJ key) goes out at once and again after
/// `copyDelays`, each copy a fresh frame; every phone holding a drop that has not fired sends
/// it (and its pass) to each new neighbour, so phones that arrive later still get it.
final class DropSyncHub: @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`.

    struct Counters: Equatable, Sendable {
        var accepted = 0
        var duplicates = 0
        var late = 0
        var tooEarly = 0
        var badSignature = 0
        var waitingForPass = 0
        var tooClose = 0
        var full = 0
        var malformed = 0
        var passesAccepted = 0
        var framesSent = 0
        /// Time requests from neighbours answered.
        var timeRequestsAnswered = 0
        /// Time replies that gave a usable sample.
        var timeSamples = 0
        /// Time replies to no request of the current round, or over the reply budget.
        var timeIgnored = 0
    }

    enum Outcome: Equatable {
        case accepted
        case duplicate
        case late
        case tooEarly
        case badSignature
        case waitingForPass
        case tooClose
        case full
    }

    static let copyDelays: [TimeInterval] = [0.5, 1.5]
    static let maxHeld = 16
    static let maxPasses = 32
    static let maxPending = 16
    /// Drops held at once that one DJ pass signed.
    static let maxHeldPerPass = 4
    /// Drops held at once that any passes signed, together: the rest of `maxHeld` is for the organizer.
    static let maxHeldViaPasses = 12
    /// A pass-signed drop may be scheduled this far ahead at most; organizer drops keep
    /// `DropRules.maximumLead`.
    static let maxPassLead: TimeInterval = 600
    /// Per link, the most drops and passes this phone offers (or heard from it) in all: the
    /// catch-up on link-up can never grow past this, however often a link comes and goes.
    static let maxContentPerLink = 24
    /// Links remembered for that; the oldest is forgotten first.
    static let maxTrackedLinks = 64

    /// Clock rounds run only while wanted (see `clockSyncWanted`). The first starts 0.3 to 1 s
    /// after a drop was verified, or 1 to 3 s after other organizer activity or a start; then
    /// every 4 s plus 0 to 2 s while a drop is pending, every 20 s plus 0 to 5 s otherwise.
    static let firstClockRoundAfterDrop: ClosedRange<TimeInterval> = 0.3...1
    static let firstClockRoundDelay: ClosedRange<TimeInterval> = 1...3
    static let pendingRoundInterval: TimeInterval = 4
    static let pendingRoundJitter: TimeInterval = 2
    static let clockRoundInterval: TimeInterval = 20
    static let clockRoundJitter: TimeInterval = 5
    /// Two requests per round, this far apart; replies count until `clockRoundLength`.
    static let clockRequestSpacing: TimeInterval = 0.4
    static let clockRoundLength: TimeInterval = 1.5
    /// From this long before a held drop's `fireAt` until it ends, no clock request is sent or
    /// answered and no correction is applied: sync never competes with a drop.
    static let blackoutLead: TimeInterval = 1
    /// Most time replies this phone sends per second, whoever asks.
    static let maxTimeRepliesPerSecond = 30
    /// The published offset moves the published drops only past this change.
    static let republishThreshold: TimeInterval = 0.002

    private struct Held {
        /// In mesh time.
        let drop: Drop
        let raw: Data
        /// The pass that signs it, sent along with it; nil for an organizer drop.
        let pass: Data?
        /// Key ID of that pass; nil for an organizer drop.
        let passKeyID: UInt64?
    }

    private let sender: DropFrameSender
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let organizerKey: OrganizerPublicKey?
    private let store: DropAccessStore
    private let clockSyncEnabled: Bool
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.drop")
    private let upcomingOut: Broadcaster<[Drop]>
    private let accessOut: Broadcaster<DropAccess>
    private let clockOut: Broadcaster<DropClockSync>

    // MARK: Queue-confined state

    private var held: [UInt64: Held] = [:]
    private var passes: [UInt64: DropPass] = [:]
    private var pending: [UInt64: DropEnvelope] = [:]
    private var credentials: (key: Curve25519.Signing.PrivateKey, pass: DropPass)?
    private var loaded = false
    private var pruneWork: MeshScheduledWork?
    private var pruneGeneration: UInt64 = 0
    private var copyWork: [MeshScheduledWork] = []
    private var counterValues = Counters()
    /// Per link, the drops and passes it delivered or was sent (by ID), so each goes to a link at
    /// most once; `linkOrder` bounds the number of links remembered.
    private var linkContent: [LinkID: Set<ContentID>] = [:]
    private var linkOrder: [LinkID] = []

    private enum ContentID: Hashable {
        case pass(UInt64)
        case drop(UInt64)
    }

    private var estimator = ClockSyncEstimator()
    /// The offset the published drops were last moved by.
    private var publishedOffset: TimeInterval = 0
    /// A round is scheduled or running; the loop stops itself when sync is no longer wanted.
    private var clockLoopActive = false
    /// The person's switch (`setParticipation`), and whether the engine runs.
    private var participating = true
    private var engineRunning = true
    /// The last organizer activity, this phone's wall clock: a drop or pass that verified, sent
    /// or received, a DJ code entered, a pass made.
    private var lastActivity: Date?
    private var clockWork: [MeshScheduledWork] = []
    /// Requests of the current round: ID to t1 (µs of mesh time).
    private var outstanding: [UInt64: Int64] = [:]
    private var lastClockUpdate: Date?
    private var replyWindowStart: Date?
    private var repliesInWindow = 0

    /// - Parameter clockSyncEnabled: whether this phone runs clock rounds (asks its neighbours
    ///   for their time). It always answers neighbours that ask. Off in unit tests of the
    ///   engine, so they see no extra traffic.
    init(
        sender: DropFrameSender,
        clock: WallClock,
        scheduler: MeshScheduler,
        organizerKey: OrganizerPublicKey?,
        store: DropAccessStore,
        clockSyncEnabled: Bool = false
    ) {
        self.sender = sender
        self.clock = clock
        self.scheduler = scheduler
        self.organizerKey = organizerKey
        self.store = store
        self.clockSyncEnabled = clockSyncEnabled
        self.upcomingOut = Broadcaster(initial: [], replaysLatest: true, bufferSize: 1)
        self.accessOut = Broadcaster(initial: DropAccess(), replaysLatest: true, bufferSize: 1)
        self.clockOut = Broadcaster(initial: DropClockSync(), replaysLatest: true, bufferSize: 1)
    }

    deinit {
        pruneWork?.cancel()
        for work in copyWork { work.cancel() }
        for work in clockWork { work.cancel() }
        upcomingOut.finish()
        accessOut.finish()
        clockOut.finish()
    }

    // MARK: - API (any thread but `queue`)

    var upcomingDrops: AsyncStream<[Drop]> { upcomingOut.stream() }

    var dropAccess: AsyncStream<DropAccess> {
        queue.sync { loadIfNeeded() }
        return accessOut.stream()
    }

    var dropClock: AsyncStream<DropClockSync> { clockOut.stream() }

    var counters: Counters { queue.sync { counterValues } }

    /// The drops held, in this phone's own clock, soonest first.
    func currentDrops() -> [Drop] {
        queue.sync { publishedDrops() }
    }

    /// Mesh time minus this phone's wall clock.
    var clockOffset: TimeInterval { queue.sync { estimator.offset } }

    /// For tests: returns once everything handed to the hub so far has been handled.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// For tests: sends one time request to all links now, as a round does.
    func sendClockRequestForTesting() {
        queue.sync { sendClockRequest() }
    }

    /// For tests: ends the current clock round now (the next one is scheduled as usual).
    func finishClockRoundForTesting() {
        queue.sync { finishClockRound() }
    }

    /// A Drop Sync frame the mesh accepted, heard at `now` (this phone's wall clock) on `link`.
    /// Called from the engine's queue.
    func receive(_ frame: MeshFrame, at now: Date, link: LinkID? = nil) {
        queue.async { [self] in handle(frame, rawNow: now, link: link) }
    }

    /// A new neighbour: send it every drop held that has not fired yet and every verified pass
    /// that is still valid (the pass of a DJ whose drop has not come yet too), each at most once
    /// per link and never what the link itself delivered; start the clock rounds at the first
    /// one. The mesh sends a verified pass or drop only once (rule 4a), so a phone that links
    /// after that gets it only here.
    func neighbourReady(_ link: LinkID) {
        queue.async { [self] in
            let now = meshNow()
            for item in held.values.sorted(by: { $0.drop.fireAt < $1.drop.fireAt }) where item.drop.fireAt > now {
                offer(item, to: link)
            }
            let valid = passes.values.filter { $0.validUntil > now }.sorted { $0.validUntil > $1.validUntil }
            for pass in valid where markContent(.pass(pass.keyID), on: link) {
                sendFrame(.dropPass, payload: pass.rawValue, to: .only(link))
            }
            // A neighbour does not start clock rounds by itself: they run only while wanted.
            startClockLoopIfWanted(first: Self.firstClockRoundDelay)
        }
    }

    /// Records `content` as known to `link`. False when it already was, or the link's budget is
    /// spent; the caller then sends nothing.
    private func markContent(_ content: ContentID, on link: LinkID) -> Bool {
        var known = linkContent[link] ?? []
        guard !known.contains(content), known.count < Self.maxContentPerLink else { return false }
        known.insert(content)
        if linkContent[link] == nil {
            linkOrder.append(link)
            if linkOrder.count > Self.maxTrackedLinks {
                linkContent.removeValue(forKey: linkOrder.removeFirst())
            }
        }
        linkContent[link] = known
        return true
    }

    /// A held drop (with its pass) to one new link, unless that link has it.
    private func offer(_ item: Held, to link: LinkID) {
        guard markContent(.drop(item.drop.id), on: link) else { return }
        if let pass = item.pass, let keyID = item.passKeyID, markContent(.pass(keyID), on: link) {
            sendFrame(.dropPass, payload: pass, to: .only(link))
        }
        sendFrame(.drop, payload: item.raw, to: .only(link))
    }

    /// The person's switch. Off: no clock request and no answer, the loop stops.
    func setParticipation(_ takesPart: Bool) {
        queue.async { [self] in
            participating = takesPart
            clockStateChanged()
        }
    }

    /// The engine runs: clock rounds may run again if wanted.
    func engineStarted() {
        queue.async { [self] in
            engineRunning = true
            clockStateChanged()
        }
    }

    /// The engine stopped: no clock timer is kept and none fires a request.
    func engineStopped() {
        queue.async { [self] in
            engineRunning = false
            clockStateChanged()
        }
    }

    /// `fireAt` is in this phone's own clock; the drop returned too.
    func sendDrop(
        fireAt localFireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String,
        organizer: OrganizerCredentials?
    ) throws -> Drop {
        try queue.sync {
            loadIfNeeded()
            let now = meshNow()
            let fireAt = localFireAt.addingTimeInterval(estimator.offset)
            let lead = fireAt.timeIntervalSince(now)
            guard lead.isFinite, lead >= DropRules.minimumLead, lead <= DropRules.maximumLead else {
                throw DropError.invalidTime
            }
            guard DropRules.durationRange.contains(duration) else { throw DropError.invalidDuration }

            let id = UInt64.random(in: UInt64.min...UInt64.max)
            let sentAtMillis = Self.millis(now)
            let fireAtMillis = Self.millis(fireAt)
            let raw: Data
            if let organizer, organizerKey != nil {
                raw = try DropCodec.makeDrop(
                    id: id, sentAtMillis: sentAtMillis, fireAtMillis: fireAtMillis, duration: duration,
                    color: color, effect: effect, message: message, signer: .organizer, keyID: 0,
                    sign: { try organizer.sign($0) }
                )
            } else if let credentials, now < credentials.pass.validUntil, credentials.pass.covers(fireAt) {
                let key = credentials.key
                raw = try DropCodec.makeDrop(
                    id: id, sentAtMillis: sentAtMillis, fireAtMillis: fireAtMillis, duration: duration,
                    color: color, effect: effect, message: message, signer: .pass,
                    keyID: credentials.pass.keyID, sign: { try key.signature(for: $0) }
                )
                passes[credentials.pass.keyID] = credentials.pass
                holdContent(credentials.pass.rawValue, of: .dropPass, until: credentials.pass.validUntil)
            } else {
                throw DropError.notAllowed
            }
            guard let envelope = DropCodec.decodeDrop(raw) else { throw DropError.notAllowed }

            switch accept(envelope, now: now) {
            case .accepted:
                break
            case .tooClose, .duplicate:
                throw DropError.tooClose
            case .late, .tooEarly:
                throw DropError.invalidTime
            case .badSignature, .waitingForPass, .full:
                throw DropError.notAllowed
            }
            guard let item = held[id] else { throw DropError.notAllowed }
            transmit(item, to: .all)
            for delay in Self.copyDelays {
                let work = scheduler.schedule(after: delay) { [weak self] in
                    self?.queue.async { [weak self] in
                        guard let self, let item = self.held[id], item.drop.fireAt > self.meshNow() else { return }
                        self.transmit(item, to: .all)
                    }
                }
                copyWork.append(work)
            }
            if copyWork.count > 32 { copyWork.removeFirst(copyWork.count - 32) }
            return localized(item.drop)
        }
    }

    func makePass(artistName: String, validFor: TimeInterval, organizer: OrganizerCredentials?) throws -> String {
        guard let organizer else { throw DropError.notAllowed }
        guard organizerKey != nil else { throw DropError.noOrganizerKey }
        guard validFor.isFinite, DropRules.passValidityRange.contains(validFor) else { throw DropError.invalidPass }
        let key = Curve25519.Signing.PrivateKey()
        let now = queue.sync {
            noteOrganizerActivity(first: Self.firstClockRoundDelay)
            return meshNow()
        }
        let pass = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation,
            validFrom: now,
            validUntil: now.addingTimeInterval(validFor),
            artistName: artistName,
            credentials: organizer
        )
        return DropCodec.makeCode(seed: key.rawRepresentation, pass: pass)
    }

    func unlock(code: String) -> Bool {
        queue.sync {
            loadIfNeeded()
            guard let organizerKey,
                  let decoded = DropCodec.decodeCode(code, key: organizerKey),
                  meshNow() < decoded.pass.validUntil else { return false }
            credentials = decoded
            passes[decoded.pass.keyID] = decoded.pass
            store.saveCode(code.trimmingCharacters(in: .whitespacesAndNewlines))
            publishAccess()
            noteOrganizerActivity(first: Self.firstClockRoundDelay)
            return true
        }
    }

    func lock() {
        queue.sync {
            loaded = true
            credentials = nil
            store.saveCode(nil)
            publishAccess()
        }
    }

    // MARK: - Receiving (queue)

    private func handle(_ frame: MeshFrame, rawNow: Date, link: LinkID?) {
        let now = rawNow.addingTimeInterval(estimator.offset)
        if frame.header.type == .timeSync {
            handleTimeSync(frame, now: now, link: link)
            return
        }
        loadIfNeeded()
        prunePending(now: now)
        switch frame.header.type {
        case .dropPass:
            guard let organizerKey, let pass = DropCodec.decodePass(frame.payload, key: organizerKey) else {
                counterValues.malformed += 1
                return
            }
            if let link { _ = markContent(.pass(pass.keyID), on: link) }
            // Verified: this pass is not delivered or relayed again until it expires.
            holdContent(pass.rawValue, of: .dropPass, until: pass.validUntil)
            guard now < pass.validUntil else { return }
            if let known = passes[pass.keyID], known.validUntil >= pass.validUntil { return }
            passes[pass.keyID] = pass
            counterValues.passesAccepted += 1
            noteOrganizerActivity(first: Self.firstClockRoundDelay)
            prunePasses(now: now)
            for envelope in pending.values where envelope.keyID == pass.keyID {
                pending.removeValue(forKey: envelope.id)
                _ = accept(envelope, now: now)
            }
        case .drop:
            guard let envelope = DropCodec.decodeDrop(frame.payload) else {
                counterValues.malformed += 1
                return
            }
            if let link { _ = markContent(.drop(envelope.id), on: link) }
            _ = accept(envelope, now: now)
        default:
            return
        }
    }

    /// Applies the receiving rules; keeps and publishes the drop when they pass. `now` is mesh time.
    @discardableResult
    private func accept(_ envelope: DropEnvelope, now: Date) -> Outcome {
        let outcome = evaluate(envelope, now: now)
        switch outcome {
        case .accepted: counterValues.accepted += 1
        case .duplicate: counterValues.duplicates += 1
        case .late: counterValues.late += 1
        case .tooEarly: counterValues.tooEarly += 1
        case .badSignature: counterValues.badSignature += 1
        case .waitingForPass: counterValues.waitingForPass += 1
        case .tooClose: counterValues.tooClose += 1
        case .full: counterValues.full += 1
        }
        return outcome
    }

    private func evaluate(_ envelope: DropEnvelope, now: Date) -> Outcome {
        if held[envelope.id] != nil { return .duplicate }
        if now > envelope.fireAt.addingTimeInterval(DropRules.lateGrace) { return .late }
        let lead = envelope.signer == .organizer ? DropRules.maximumLead : Self.maxPassLead
        let horizon = now.addingTimeInterval(lead + DropCodec.clockTolerance)
        if envelope.fireAt > horizon || envelope.sentAt > now.addingTimeInterval(DropCodec.clockTolerance) {
            return .tooEarly
        }

        let signer: DropSigner
        var passRaw: Data?
        switch envelope.signer {
        case .organizer:
            guard let organizerKey, DropCodec.verifiesOrganizerDrop(envelope, key: organizerKey) else {
                return .badSignature
            }
            signer = .organizer
        case .pass:
            guard let pass = passes[envelope.keyID] else {
                if pending.count < Self.maxPending || pending[envelope.id] != nil {
                    pending[envelope.id] = envelope
                }
                return .waitingForPass
            }
            guard pass.verifies(envelope), pass.covers(envelope.fireAt) else { return .badSignature }
            signer = .artist(name: pass.artistName)
            passRaw = pass.rawValue
        }
        // The signature verified: this drop is not delivered or relayed again until it ends,
        // however often it is sent to new neighbours (rule 4a). Held whatever the rest says
        // (gap, room): the bytes are genuine.
        holdContent(envelope.rawValue, of: .drop, until: envelope.endsAt)
        noteOrganizerActivity(first: Self.firstClockRoundAfterDrop)

        pruneHeld(now: now)
        let gap = DropRules.minimumGap
        let conflicts = held.values.filter { other in
            let clear = envelope.fireAt >= other.drop.endsAt.addingTimeInterval(gap)
                || envelope.endsAt.addingTimeInterval(gap) <= other.drop.fireAt
            return !clear
        }
        var evicted = Set(conflicts.map(\.drop.id))
        if envelope.signer == .organizer {
            // The organizer comes first: it gives way to no pass-signed drop, only to another
            // organizer drop (a clash with one refuses it, and nothing is evicted).
            if conflicts.contains(where: { $0.passKeyID == nil }) { return .tooClose }
            if held.count - evicted.count >= Self.maxHeld {
                let farthest = held.values
                    .filter { $0.passKeyID != nil && !evicted.contains($0.drop.id) }
                    .max { $0.drop.fireAt < $1.drop.fireAt }
                guard let farthest else { return .full }
                evicted.insert(farthest.drop.id)
            }
        } else {
            if !conflicts.isEmpty { return .tooClose }
            let viaPasses = held.values.filter { $0.passKeyID != nil }
            guard viaPasses.count < Self.maxHeldViaPasses,
                  viaPasses.filter({ $0.passKeyID == envelope.keyID }).count < Self.maxHeldPerPass,
                  held.count < Self.maxHeld else { return .full }
        }
        for id in evicted { held.removeValue(forKey: id) }
        held[envelope.id] = Held(
            drop: envelope.drop(signer: signer), raw: envelope.rawValue, pass: passRaw,
            passKeyID: passRaw == nil ? nil : envelope.keyID
        )
        pending.removeValue(forKey: envelope.id)
        publishDrops(now: now)
        return .accepted
    }

    // MARK: - Clock correction (queue)

    /// This phone's wall clock plus the offset.
    private func meshNow() -> Date {
        clock.now().addingTimeInterval(estimator.offset)
    }

    private func handleTimeSync(_ frame: MeshFrame, now: Date, link: LinkID?) {
        // Only a neighbour's own frame (ttl 0) measures the link it came over.
        guard let link, frame.header.ttl == 0, let message = TimeSyncMessage(decoding: frame.payload) else {
            counterValues.malformed += 1
            return
        }
        switch message.kind {
        case .request:
            guard participating, engineRunning, !inBlackout(now: now), allowReply(at: now) else {
                counterValues.timeIgnored += 1
                return
            }
            let reply = TimeSyncMessage(
                kind: .reply,
                requestID: message.requestID,
                t1: message.t1,
                t2: TimeSyncMessage.micros(now),
                t3: TimeSyncMessage.micros(meshNow())
            )
            sendLinkLocal(reply, to: .only(link))
            counterValues.timeRequestsAnswered += 1
        case .reply:
            // Several neighbours answer the same request, so it stays outstanding until the round ends.
            guard let t1 = outstanding[message.requestID], t1 == message.t1,
                  estimator.add(
                      link: link,
                      t1: TimeSyncMessage.seconds(t1),
                      t2: TimeSyncMessage.seconds(message.t2),
                      t3: TimeSyncMessage.seconds(message.t3),
                      t4: now.timeIntervalSince1970
                  ) != nil else {
                counterValues.timeIgnored += 1
                return
            }
            counterValues.timeSamples += 1
        }
    }

    /// At most `maxTimeRepliesPerSecond` replies in any one-second window.
    private func allowReply(at now: Date) -> Bool {
        if let start = replyWindowStart, now >= start, now.timeIntervalSince(start) < 1 {
            guard repliesInWindow < Self.maxTimeRepliesPerSecond else { return false }
            repliesInWindow += 1
        } else {
            replyWindowStart = now
            repliesInWindow = 1
        }
        return true
    }

    // MARK: Clock rounds: when they run

    /// Whether this phone asks its neighbours for the time now: it takes part, the engine runs,
    /// and either a drop is held that has not ended or organizer activity was within
    /// `DropRules.clockSyncWindow`. Never otherwise: an idle phone has no clock timer at all.
    private func clockSyncWanted() -> Bool {
        guard clockSyncEnabled, participating, engineRunning else { return false }
        return hasPendingDrop(now: meshNow()) || recentActivity()
    }

    private func recentActivity() -> Bool {
        guard let lastActivity else { return false }
        return clock.now().timeIntervalSince(lastActivity) <= DropRules.clockSyncWindow
    }

    private func hasPendingDrop(now: Date) -> Bool {
        held.values.contains { $0.drop.endsAt > now }
    }

    /// From `blackoutLead` before a held drop's `fireAt` until it ends.
    private func inBlackout(now: Date) -> Bool {
        held.values.contains { now >= $0.drop.fireAt.addingTimeInterval(-Self.blackoutLead) && now < $0.drop.endsAt }
    }

    private func noteOrganizerActivity(first: ClosedRange<TimeInterval>) {
        lastActivity = clock.now()
        startClockLoopIfWanted(first: first)
    }

    private func startClockLoopIfWanted(first: ClosedRange<TimeInterval>) {
        guard !clockLoopActive, clockSyncWanted() else { return }
        clockLoopActive = true
        scheduleClockRound(after: Double.random(in: first))
    }

    /// The switch or the engine changed: start the loop if wanted, or stop it and its timers.
    private func clockStateChanged() {
        if clockSyncWanted() {
            startClockLoopIfWanted(first: Self.firstClockRoundDelay)
        } else {
            stopClockLoop()
        }
    }

    private func stopClockLoop() {
        clockLoopActive = false
        for work in clockWork { work.cancel() }
        clockWork.removeAll()
        outstanding.removeAll()
        estimator.discardRound()
    }

    private func scheduleClockRound(after delay: TimeInterval) {
        let work = scheduler.schedule(after: delay) { [weak self] in
            self?.queue.async { [weak self] in self?.runClockRound() }
        }
        keepClockWork(work)
    }

    private func runClockRound() {
        guard clockLoopActive else { return }
        guard clockSyncWanted() else {
            stopClockLoop()
            return
        }
        guard !inBlackout(now: meshNow()) else {
            // A drop is about to fire or is firing: no request now; try again after.
            scheduleClockRound(after: nextClockRoundDelay())
            return
        }
        outstanding.removeAll()
        sendClockRequest()
        keepClockWork(scheduler.schedule(after: Self.clockRequestSpacing) { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, self.clockLoopActive, !self.inBlackout(now: self.meshNow()) else { return }
                self.sendClockRequest()
            }
        })
        keepClockWork(scheduler.schedule(after: Self.clockRoundLength) { [weak self] in
            self?.queue.async { [weak self] in self?.finishClockRound() }
        })
    }

    private func nextClockRoundDelay() -> TimeInterval {
        hasPendingDrop(now: meshNow())
            ? Self.pendingRoundInterval + Double.random(in: 0...Self.pendingRoundJitter)
            : Self.clockRoundInterval + Double.random(in: 0...Self.clockRoundJitter)
    }

    private func sendClockRequest() {
        let id = UInt64.random(in: UInt64.min...UInt64.max)
        let t1 = TimeSyncMessage.micros(meshNow())
        outstanding[id] = t1
        sendLinkLocal(TimeSyncMessage(kind: .request, requestID: id, t1: t1), to: .all)
    }

    private func finishClockRound() {
        // Replies that arrive later would mix the old offset with the new one: ignored.
        outstanding.removeAll()
        if inBlackout(now: meshNow()) {
            // A drop is about to fire or is firing: no correction moves it now.
            estimator.discardRound()
        } else {
            estimator.finishRound(neighbours: sender.neighbourCount())
            if estimator.lastRoundNeighbours > 0 {
                lastClockUpdate = meshNow()
            }
        }
        publishClock()
        if abs(estimator.offset - publishedOffset) > Self.republishThreshold {
            publishDrops(now: meshNow())
        }
        guard clockLoopActive else { return }
        if clockSyncWanted() {
            scheduleClockRound(after: nextClockRoundDelay())
        } else {
            clockLoopActive = false
        }
    }

    private func publishClock() {
        clockOut.send(DropClockSync(
            offset: estimator.offset,
            neighbours: estimator.lastRoundNeighbours,
            updatedAt: lastClockUpdate.map { $0.addingTimeInterval(-estimator.offset) }
        ))
    }

    /// A `timeSync` frame with ttl 0: link-local, never relayed.
    private func sendLinkLocal(_ message: TimeSyncMessage, to target: LinkTarget) {
        let payload = message.encoded()
        var header = sender.makeDropHeader(type: .timeSync, payloadLength: payload.count)
        header.ttl = 0
        sender.sendDropFrame(MeshFrame(header: header, payload: payload), to: target)
    }

    private func keepClockWork(_ work: MeshScheduledWork) {
        clockWork.append(work)
        if clockWork.count > 8 { clockWork.removeFirst(clockWork.count - 8) }
    }

    // MARK: - Sending (queue)

    /// Holds the content key of a verified drop or pass in the mesh until `until` (mesh time).
    private func holdContent(_ payload: Data, of type: MeshFrameType, until: Date) {
        sender.holdSignedContent(payload, of: type, until: until.addingTimeInterval(-estimator.offset))
    }

    private func transmit(_ item: Held, to target: LinkTarget) {
        if let pass = item.pass {
            sendFrame(.dropPass, payload: pass, to: target)
        }
        sendFrame(.drop, payload: item.raw, to: target)
    }

    private func sendFrame(_ type: MeshFrameType, payload: Data, to target: LinkTarget) {
        let header = sender.makeDropHeader(type: type, payloadLength: payload.count)
        sender.sendDropFrame(MeshFrame(header: header, payload: payload), to: target)
        counterValues.framesSent += 1
    }

    // MARK: - State (queue)

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let code = store.loadCode() {
            if let organizerKey,
               let decoded = DropCodec.decodeCode(code, key: organizerKey),
               meshNow() < decoded.pass.validUntil {
                credentials = decoded
                passes[decoded.pass.keyID] = decoded.pass
            } else {
                // Expired, or made for another organizer key: of no use any more.
                store.saveCode(nil)
            }
        }
        publishAccess()
    }

    private func publishAccess() {
        accessOut.send(DropAccess(
            artistName: credentials?.pass.artistName,
            passValidUntil: credentials?.pass.validUntil.addingTimeInterval(-estimator.offset)
        ))
    }

    /// A held drop with its times moved from mesh time to this phone's clock.
    private func localized(_ drop: Drop) -> Drop {
        let shift = -estimator.offset
        return Drop(
            id: drop.id,
            sentAt: drop.sentAt.addingTimeInterval(shift),
            fireAt: drop.fireAt.addingTimeInterval(shift),
            duration: drop.duration,
            color: drop.color,
            effect: drop.effect,
            message: drop.message,
            signer: drop.signer
        )
    }

    private func publishedDrops() -> [Drop] {
        held.values.map { localized($0.drop) }.sorted { $0.fireAt < $1.fireAt }
    }

    private func publishDrops(now: Date) {
        pruneHeld(now: now)
        publishedOffset = estimator.offset
        upcomingOut.send(publishedDrops())
        schedulePrune(now: now)
    }

    /// Removes the drops that have ended. Returns whether any was removed.
    @discardableResult
    private func pruneHeld(now: Date) -> Bool {
        let ended = held.filter { $0.value.drop.endsAt <= now }.map(\.key)
        for id in ended { held.removeValue(forKey: id) }
        return !ended.isEmpty
    }

    private func prunePending(now: Date) {
        let late = pending.filter { now > $0.value.fireAt.addingTimeInterval(DropRules.lateGrace) }.map(\.key)
        for id in late { pending.removeValue(forKey: id) }
    }

    private func prunePasses(now: Date) {
        let expired = passes.filter { $0.value.validUntil <= now }.map(\.key)
        for id in expired where id != credentials?.pass.keyID { passes.removeValue(forKey: id) }
        while passes.count > Self.maxPasses,
              let oldest = passes.filter({ $0.key != credentials?.pass.keyID })
                .min(by: { $0.value.validUntil < $1.value.validUntil }) {
            passes.removeValue(forKey: oldest.key)
        }
    }

    /// Runs `publishDrops` again when the next drop ends, so it leaves the list on time.
    private func schedulePrune(now: Date) {
        pruneWork?.cancel()
        pruneWork = nil
        guard let next = held.values.map(\.drop.endsAt).min() else { return }
        pruneGeneration &+= 1
        let generation = pruneGeneration
        let delay = max(0.05, next.timeIntervalSince(now) + 0.05)
        pruneWork = scheduler.schedule(after: delay) { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, generation == self.pruneGeneration else { return }
                self.publishDrops(now: self.meshNow())
            }
        }
    }

    private static func millis(_ date: Date) -> UInt64 {
        let value = (date.timeIntervalSince1970 * 1000).rounded()
        guard value.isFinite, value > 0 else { return 0 }
        return value >= Double(UInt64.max) ? UInt64.max : UInt64(value)
    }
}
