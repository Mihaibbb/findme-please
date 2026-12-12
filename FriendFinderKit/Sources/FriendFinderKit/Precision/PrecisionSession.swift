import Foundation
import os

extension Log {
    static let precision = Logger(subsystem: "app.findme.FriendFinderKit", category: "precision")
}

/// Timing of `PrecisionSession`.
struct PrecisionConfig: Sendable, Equatable {
    /// An unanswered offer is sent again this often...
    var offerResendInterval: TimeInterval = 3
    /// ...until this long after it was first sent; then the attempt ends as `friendNotReachable`.
    var offerTimeout: TimeInterval = 15
    /// Without a measurement for this long, `ranging` drops to `searching`.
    var searchingAfter: TimeInterval = 3
    /// Without a measurement for this long (since the last one, or since ranging began), the
    /// attempt ends as `friendNotReachable`.
    var giveUpWithoutMeasurement: TimeInterval = 60
    /// After the radio invalidates the session, a fresh offer goes out at most this often.
    var restartSpacing: TimeInterval = 5
    /// After this many fresh offers caused by invalidation with no measurement in between,
    /// the attempt ends as `sessionFailed`. A refused permission ends it at once, and the one
    /// retry without camera assistance does not count.
    var maxRestartsWithoutMeasurement = 3
    /// Ask for camera assistance (ARKit) where the phone supports it. On iPhone 14 and later
    /// it is the only way to get a direction to another phone.
    var useCameraAssistance = true

    static let standard = PrecisionConfig()
}

/// The precision-finding state machine for one phone: the discovery-token exchange with one
/// friend, the ranging session that follows, and the public `PrecisionState`.
///
/// Not thread-safe and without a queue of its own: the engine owns it on its queue and passes
/// the time to every method. Methods return the packets to send, each addressed to one friend
/// (`PrecisionPacket.to`); the engine seals and sends them in order. The engine calls
/// `tick(now:)` about once a second, and forwards ranging events, with their generation, to
/// `handle(_:generation:now:)`.
///
/// The exchange: the finder sends an offer (its archived discovery token, in parts, with a
/// fresh random session nonce); the friend answers with its own token under the same nonce;
/// both run ranging against the other's token. Stop and decline end it, under that nonce.
/// When both offer at once, the smaller member ID keeps its offer and the other answers.
///
/// Stale input is ignored: an offer under a nonce this phone already offered, answered or
/// declined (a late copy of a finished exchange), and a ranging event from a radio session
/// that has since been replaced or stopped (its generation is not the live one).
final class PrecisionSession {
    private enum Role {
        case offerer
        case answerer
    }

    private struct Offering {
        let friend: FriendID
        let nonce: UInt32
        let localToken: PrecisionLocalToken
        let parts: [PrecisionPacket]
        let startedAt: Date
        var lastSentAt: Date
        /// The last reading of an earlier session with this friend, kept through a restart.
        var reading: PrecisionReading?
    }

    private struct Ranging {
        let friend: FriendID
        let nonce: UInt32
        let role: Role
        /// The friend's archived token this session runs against.
        let peerToken: Data
        /// The answer, kept so a repeated offer (our answer was lost) gets it again.
        let answerParts: [PrecisionPacket]
        let startedAt: Date
        var lastMeasurementAt: Date?
        var isMeasuring = false
        var reading: PrecisionReading?
    }

    private enum Phase {
        case idle
        case offering(Offering)
        case ranging(Ranging)
        /// The attempt with `friend` is over; the state shows `availability`.
        case ended(friend: FriendID, availability: PrecisionAvailability)
    }

    /// A bounded set of (friend, nonce) pairs; the oldest is forgotten first.
    private struct NonceMemory {
        let capacity: Int
        private(set) var entries: [(friend: FriendID, nonce: UInt32)] = []

        init(capacity: Int) { self.capacity = capacity }

        func contains(friend: FriendID, nonce: UInt32) -> Bool {
            entries.contains { $0.friend == friend && $0.nonce == nonce }
        }

        mutating func insert(friend: FriendID, nonce: UInt32) {
            guard !contains(friend: friend, nonce: nonce) else { return }
            entries.append((friend, nonce))
            if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        }

        mutating func removeAll() { entries.removeAll() }
    }

    /// Wraps the injected generator so it can be stored and used with `inout`.
    private struct AnyGenerator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    let me: FriendID
    let config: PrecisionConfig
    private let ranging: any PrecisionRanging
    private var random: AnyGenerator
    private var phase = Phase.idle
    private var reassembler = PrecisionTokenReassembler()
    private var isInBackground = false
    private var lastNonce: UInt32?
    /// The generation of the radio session this machine runs (from `makeLocalToken()`), or
    /// `nil` when it runs none. Events of any other generation are stale.
    private var liveGeneration: UInt64?
    /// `true` when this phone's user started the current (or background-ended) attempt, as
    /// opposed to this phone answering the friend's offer. Only such an attempt starts over
    /// when the app comes back to the foreground.
    private var startedByUser = false

    // Per attempt; `finish(_:)` resets these.
    /// The radio invalidated the session; `tick` sends a fresh offer when spacing allows.
    private var restartPending = false
    private var restartsWithoutMeasurement = 0
    /// Camera assistance could not run in this attempt, so it is no longer asked for.
    private var cameraAssistanceDropped = false
    /// The pending restart is the one retry without camera assistance; it is not counted.
    private var restartIsCameraFallback = false
    /// Nonces of the friend's offers that lost the tie-break during this attempt, so a late
    /// copy of one is not taken for the friend starting over. When our offer is answered the
    /// friend has given them up, so they move to `finishedOffers`; when the attempt ends
    /// otherwise they are forgotten, so the friend's still-running offer can be accepted.
    private var supersededOffers = NonceMemory(capacity: 8)

    private var lastRestartAt: Date?
    /// Nonces of exchanges this phone offered, answered or declined, per friend. They are all
    /// over or running; an offer under one of them is a late copy and is ignored (except a
    /// repeated offer of the exchange running now, which gets the answer again).
    private var finishedOffers = NonceMemory(capacity: 32)

    init(
        me: FriendID,
        ranging: any PrecisionRanging,
        config: PrecisionConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.me = me
        self.ranging = ranging
        self.config = config
        self.random = AnyGenerator(base: random)
    }

    private var capabilities: PrecisionCapabilities { ranging.capabilities }
    private var isSupported: Bool { capabilities.supportsDistance }
    private var cameraAssistance: Bool {
        config.useCameraAssistance && capabilities.supportsCameraAssistance && !cameraAssistanceDropped
    }

    // MARK: State

    var state: PrecisionState {
        switch phase {
        case .idle:
            return isSupported ? .idle : PrecisionState(friend: nil, availability: .unsupported, reading: nil)
        case .offering(let offering):
            return PrecisionState(friend: offering.friend, availability: .searching, reading: offering.reading)
        case .ranging(let ranging):
            return PrecisionState(
                friend: ranging.friend,
                availability: ranging.isMeasuring && !restartPending ? .ranging : .searching,
                reading: ranging.reading
            )
        case .ended(let friend, let availability):
            return PrecisionState(friend: friend, availability: availability, reading: nil)
        }
    }

    /// The friend of a running attempt (offering or ranging); `nil` when idle or ended.
    var activeFriend: FriendID? {
        switch phase {
        case .offering(let offering): return offering.friend
        case .ranging(let ranging): return ranging.friend
        case .idle, .ended: return nil
        }
    }

    private var activeNonce: UInt32? {
        switch phase {
        case .offering(let offering): return offering.nonce
        case .ranging(let ranging): return ranging.nonce
        case .idle, .ended: return nil
        }
    }

    // MARK: Commands

    /// Starts finding `friend` precisely. Replaces an attempt with another friend (which is
    /// told to stop). Does nothing while already finding `friend`.
    func start(friend: FriendID, now: Date) -> [PrecisionPacket] {
        guard friend != me else { return [] }
        if activeFriend == friend {
            startedByUser = true
            return []
        }
        var packets = endActive(reason: .none)
        startedByUser = true
        guard isSupported else {
            finish(.ended(friend: friend, availability: .unsupported))
            return packets
        }
        guard !isInBackground else {
            finish(.ended(friend: friend, availability: .unavailable(reason: .appInBackground)))
            return packets
        }
        packets += beginOffer(to: friend, now: now, reading: nil)
        return packets
    }

    /// Stops finding; tells the friend. The state becomes idle.
    func stop(now: Date) -> [PrecisionPacket] {
        let packets = endActive(reason: .none)
        startedByUser = false
        finish(.idle)
        return packets
    }

    /// This app went to the background: ranging stops and the friend is told why.
    func appDidEnterBackground(now: Date) -> [PrecisionPacket] {
        isInBackground = true
        guard let friend = activeFriend else { return [] }
        let packets = endActive(reason: .inBackground)
        finish(.ended(friend: friend, availability: .unavailable(reason: .appInBackground)))
        return packets
    }

    /// This app is in the foreground again. An attempt this phone's user started, and the
    /// background ended, starts over. One this phone only answered becomes idle: the friend
    /// was told, and starting it from here would override whatever the friend's user did since.
    func appDidBecomeActive(now: Date) -> [PrecisionPacket] {
        isInBackground = false
        guard case .ended(let friend, .unavailable(reason: .appInBackground)) = phase else { return [] }
        finish(.idle)
        guard startedByUser else { return [] }
        return start(friend: friend, now: now)
    }

    // MARK: Packets

    /// A decrypted precision packet from group member `sender`.
    func handle(_ packet: PrecisionPacket, from sender: FriendID, now: Date) -> [PrecisionPacket] {
        guard packet.to == me, packet.from == sender, sender != me else { return [] }
        switch packet.kind {
        case .offer: return handleOffer(packet, now: now)
        case .answer: return handleAnswer(packet, now: now)
        case .stop, .decline: return handleEnd(packet)
        }
    }

    private func handleOffer(_ packet: PrecisionPacket, now: Date) -> [PrecisionPacket] {
        let friend = packet.from
        func decline(_ reason: PrecisionPacket.Reason) -> [PrecisionPacket] {
            // One decline per offer, not one per part.
            guard packet.partIndex == 0 else { return [] }
            return [.control(from: me, to: friend, kind: .decline, reason: reason, sessionNonce: packet.sessionNonce)]
        }
        guard isSupported else { return decline(.unsupported) }
        let nonce = packet.sessionNonce

        if case .ranging(let ranging) = phase, ranging.friend == friend, ranging.nonce == nonce {
            guard ranging.role == .answerer, reassembler.add(packet, now: now) != nil else { return [] }
            // The offerer did not get our answer: send it again.
            return ranging.answerParts
        }
        // A late copy of an exchange that is over, or of an offer that lost the tie-break.
        if finishedOffers.contains(friend: friend, nonce: nonce) || supersededOffers.contains(friend: friend, nonce: nonce) {
            return []
        }
        func declineForGood(_ reason: PrecisionPacket.Reason) -> [PrecisionPacket] {
            // The friend ends its attempt on the decline; later copies of the offer are late.
            if packet.partIndex == 0 { finishedOffers.insert(friend: friend, nonce: nonce) }
            return decline(reason)
        }
        guard !isInBackground else { return declineForGood(.inBackground) }

        var reusableToken: PrecisionLocalToken?
        var runningPeerToken: Data?
        switch phase {
        case .idle, .ended:
            break
        case .offering(let offering):
            guard offering.friend == friend else { return declineForGood(.busy) }
            // Both offered at once: the smaller member ID keeps its offer.
            if me.rawValue < friend.rawValue {
                supersededOffers.insert(friend: friend, nonce: nonce)
                return []
            }
            // Answer theirs with the token of our own offer: that session has not run yet.
            reusableToken = offering.localToken
        case .ranging(let ranging):
            guard ranging.friend == friend else { return declineForGood(.busy) }
            // A new nonce: the friend started over (its session ended). Accept it below.
            runningPeerToken = ranging.peerToken
        }

        guard let peerToken = reassembler.add(packet, now: now) else { return [] }
        if peerToken == runningPeerToken {
            // Not a new session: a starting-over friend always sends a fresh token. This is a
            // late copy of the friend's own offer that lost the tie-break and arrived after the
            // friend answered ours with that same token.
            finishedOffers.insert(friend: friend, nonce: nonce)
            return []
        }
        return accept(offerFrom: friend, nonce: nonce, peerToken: peerToken, localToken: reusableToken, now: now)
    }

    private func accept(
        offerFrom friend: FriendID, nonce: UInt32, peerToken: Data, localToken: PrecisionLocalToken?, now: Date
    ) -> [PrecisionPacket] {
        let reading = currentReading(for: friend)
        // From idle or ended this is the friend's attempt, not one this phone's user started.
        if activeFriend == nil { startedByUser = false }
        finishedOffers.insert(friend: friend, nonce: nonce)
        restartPending = false
        restartIsCameraFallback = false
        let token: PrecisionLocalToken?
        if let localToken {
            token = localToken
        } else {
            token = ranging.makeLocalToken()
            liveGeneration = token?.generation
        }
        guard let token,
              let answer = PrecisionPacket.parts(from: me, to: friend, kind: .answer, sessionNonce: nonce, token: token.data),
              ranging.begin(peerToken: peerToken, cameraAssistance: cameraAssistance) else {
            stopRadio()
            finish(.ended(friend: friend, availability: .unavailable(reason: .sessionFailed)))
            Log.precision.error("could not accept an offer")
            return [.control(from: me, to: friend, kind: .decline, reason: .failed, sessionNonce: nonce)]
        }
        lastNonce = nonce
        retireSupersededOffers()
        phase = .ranging(Ranging(
            friend: friend, nonce: nonce, role: .answerer, peerToken: peerToken, answerParts: answer,
            startedAt: now, reading: reading
        ))
        Log.precision.info("offer accepted; ranging")
        return answer
    }

    private func handleAnswer(_ packet: PrecisionPacket, now: Date) -> [PrecisionPacket] {
        guard case .offering(let offering) = phase,
              offering.friend == packet.from,
              offering.nonce == packet.sessionNonce,
              let peerToken = reassembler.add(packet, now: now) else { return [] }
        guard ranging.begin(peerToken: peerToken, cameraAssistance: cameraAssistance) else {
            stopRadio()
            finish(.ended(friend: offering.friend, availability: .unavailable(reason: .sessionFailed)))
            Log.precision.error("could not run against the answer")
            return [.control(from: me, to: offering.friend, kind: .stop, reason: .failed, sessionNonce: offering.nonce)]
        }
        // The friend answered ours, so it gave up any offer of its own that lost the tie-break.
        retireSupersededOffers()
        phase = .ranging(Ranging(
            friend: offering.friend, nonce: offering.nonce, role: .offerer, peerToken: peerToken, answerParts: [],
            startedAt: now, reading: offering.reading
        ))
        Log.precision.info("answer received; ranging")
        return []
    }

    private func handleEnd(_ packet: PrecisionPacket) -> [PrecisionPacket] {
        guard let friend = activeFriend, friend == packet.from, activeNonce == packet.sessionNonce else { return [] }
        let reason: PrecisionUnavailableReason
        switch packet.reason {
        case .inBackground: reason = .friendAppInBackground
        case .unsupported: reason = .friendUnsupported
        case .failed: reason = .sessionFailed
        case .none, .busy: reason = .friendNotReachable
        }
        stopRadio()
        finish(.ended(friend: friend, availability: .unavailable(reason: reason)))
        Log.precision.info("friend ended the attempt")
        return []
    }

    // MARK: Ranging events

    /// An event from the radio session of `generation` (see `PrecisionLocalToken`). Events of
    /// a session that was replaced or stopped are ignored. Returns the packets to send: a
    /// refused permission ends the attempt at once and tells the friend.
    func handle(_ event: PrecisionRangingEvent, generation: UInt64, now: Date) -> [PrecisionPacket] {
        guard !isInBackground, generation == liveGeneration else { return [] }
        if case .invalidated(let failure) = event { return handleInvalidation(failure) }
        guard case .ranging(var current) = phase else { return [] }
        switch event {
        case .measurement(let distance, let direction):
            guard distance != nil || direction != nil, !restartPending else { return [] }
            current.lastMeasurementAt = now
            current.isMeasuring = true
            current.reading = PrecisionReading(
                friend: current.friend,
                distanceMeters: distance,
                directionDegrees: direction,
                directionNeedsCamera: cameraAssistance && direction == nil,
                updatedAt: now
            )
            restartsWithoutMeasurement = 0
        case .peerLost, .suspended, .resumed, .invalidated:
            current.isMeasuring = false
        }
        phase = .ranging(current)
        return []
    }

    private func handleInvalidation(_ failure: PrecisionRangingFailure) -> [PrecisionPacket] {
        // That session is dead; nothing more is expected from it.
        liveGeneration = nil
        guard let friend = activeFriend else { return [] }
        if case .ranging(var current) = phase {
            current.isMeasuring = false
            phase = .ranging(current)
        }
        switch failure {
        case .permissionDenied:
            let packets = endActive(reason: .failed)
            finish(.ended(friend: friend, availability: .unavailable(reason: .sessionFailed)))
            Log.precision.error("ranging not allowed; giving up")
            return packets
        case .cameraAssistanceUnavailable where cameraAssistance:
            // Once per attempt: without the camera, distance (and on older phones direction)
            // still works.
            cameraAssistanceDropped = true
            restartIsCameraFallback = true
            Log.precision.info("camera assistance unavailable; retrying without it")
        case .cameraAssistanceUnavailable, .other:
            break
        }
        restartPending = true
        return []
    }

    // MARK: Time

    func tick(now: Date) -> [PrecisionPacket] {
        guard !isInBackground else { return [] }
        if restartPending, let friend = activeFriend {
            if let lastRestartAt, now.timeIntervalSince(lastRestartAt) < config.restartSpacing { return [] }
            if restartIsCameraFallback {
                restartIsCameraFallback = false
            } else {
                guard restartsWithoutMeasurement < config.maxRestartsWithoutMeasurement else {
                    let packets = endActive(reason: .failed)
                    finish(.ended(friend: friend, availability: .unavailable(reason: .sessionFailed)))
                    Log.precision.error("ranging keeps failing; giving up")
                    return packets
                }
                restartsWithoutMeasurement += 1
            }
            let reading = currentReading(for: friend)
            lastRestartAt = now
            Log.precision.info("ranging invalidated; offering again")
            return beginOffer(to: friend, now: now, reading: reading)
        }
        switch phase {
        case .idle, .ended:
            return []
        case .offering(var offering):
            if now.timeIntervalSince(offering.startedAt) >= config.offerTimeout {
                let packets = endActive(reason: .none)
                finish(.ended(friend: offering.friend, availability: .unavailable(reason: .friendNotReachable)))
                Log.precision.info("no answer to the offer")
                return packets
            }
            guard now.timeIntervalSince(offering.lastSentAt) >= config.offerResendInterval else { return [] }
            offering.lastSentAt = now
            phase = .offering(offering)
            return offering.parts
        case .ranging(var current):
            let since = now.timeIntervalSince(current.lastMeasurementAt ?? current.startedAt)
            if since >= config.giveUpWithoutMeasurement {
                let packets = endActive(reason: .none)
                finish(.ended(friend: current.friend, availability: .unavailable(reason: .friendNotReachable)))
                Log.precision.info("no measurement for too long")
                return packets
            }
            if current.isMeasuring, since >= config.searchingAfter {
                current.isMeasuring = false
                phase = .ranging(current)
            }
            return []
        }
    }

    // MARK: Helpers

    /// Makes a fresh local token and nonce and enters `offering`. Returns the offer parts.
    private func beginOffer(to friend: FriendID, now: Date, reading: PrecisionReading?) -> [PrecisionPacket] {
        restartPending = false
        let nonce = freshNonce()
        finishedOffers.insert(friend: friend, nonce: nonce)
        let token = ranging.makeLocalToken()
        liveGeneration = token?.generation
        guard let token,
              let parts = PrecisionPacket.parts(from: me, to: friend, kind: .offer, sessionNonce: nonce, token: token.data) else {
            stopRadio()
            finish(.ended(friend: friend, availability: .unavailable(reason: .sessionFailed)))
            Log.precision.error("no local token")
            return []
        }
        phase = .offering(Offering(
            friend: friend, nonce: nonce, localToken: token, parts: parts,
            startedAt: now, lastSentAt: now, reading: reading
        ))
        return parts
    }

    /// Stops the radio and, if an attempt is running, returns a stop for the friend.
    /// The phase becomes idle; the caller may set another with `finish(_:)`.
    private func endActive(reason: PrecisionPacket.Reason) -> [PrecisionPacket] {
        guard let friend = activeFriend, let nonce = activeNonce else {
            finish(phase)
            return []
        }
        stopRadio()
        finish(.idle)
        return [.control(from: me, to: friend, kind: .stop, reason: reason, sessionNonce: nonce)]
    }

    /// Enters `next`, which is `.idle` or `.ended`: the attempt is over, so its per-attempt
    /// state goes.
    private func finish(_ next: Phase) {
        phase = next
        restartPending = false
        restartsWithoutMeasurement = 0
        cameraAssistanceDropped = false
        restartIsCameraFallback = false
        supersededOffers.removeAll()
    }

    private func stopRadio() {
        ranging.stop()
        liveGeneration = nil
    }

    /// The friend answered or offered anew, so its offers that lost the tie-break are over.
    private func retireSupersededOffers() {
        for entry in supersededOffers.entries {
            finishedOffers.insert(friend: entry.friend, nonce: entry.nonce)
        }
        supersededOffers.removeAll()
    }

    private func currentReading(for friend: FriendID) -> PrecisionReading? {
        switch phase {
        case .offering(let offering) where offering.friend == friend: return offering.reading
        case .ranging(let ranging) where ranging.friend == friend: return ranging.reading
        default: return nil
        }
    }

    /// A random nonce that differs from the last one used, so a stale packet is never taken
    /// for the current attempt.
    private func freshNonce() -> UInt32 {
        var nonce: UInt32
        repeat {
            nonce = UInt32.random(in: .min ... .max, using: &random)
        } while nonce == lastNonce
        lastNonce = nonce
        return nonce
    }
}
