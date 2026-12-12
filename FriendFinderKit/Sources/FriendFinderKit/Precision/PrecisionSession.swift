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
    /// the attempt ends as `sessionFailed` (for example when the user denied permission).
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
/// `tick(now:)` about once a second, and forwards ranging events with `handle(_:now:)`.
///
/// The exchange: the finder sends an offer (its archived discovery token, in parts, with a
/// fresh random session nonce); the friend answers with its own token under the same nonce;
/// both run ranging against the other's token. Stop and decline end it, under that nonce.
/// When both offer at once, the smaller member ID keeps its offer and the other answers.
final class PrecisionSession {
    private enum Role {
        case offerer
        case answerer
    }

    private struct Offering {
        let friend: FriendID
        let nonce: UInt32
        let localToken: Data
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
    /// The radio invalidated the session; `tick` sends a fresh offer when spacing allows.
    private var restartPending = false
    private var lastRestartAt: Date?
    private var restartsWithoutMeasurement = 0
    /// Nonces of offers that lost the tie-break, newest last, so a late copy of one is not
    /// taken for the friend starting over.
    private var supersededOffers: [(friend: FriendID, nonce: UInt32)] = []
    private static let supersededOfferMemory = 8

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
    private var cameraAssistance: Bool { config.useCameraAssistance && capabilities.supportsCameraAssistance }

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
        if activeFriend == friend { return [] }
        var packets = endActive(reason: .none)
        guard isSupported else {
            phase = .ended(friend: friend, availability: .unsupported)
            return packets
        }
        guard !isInBackground else {
            phase = .ended(friend: friend, availability: .unavailable(reason: .appInBackground))
            return packets
        }
        restartsWithoutMeasurement = 0
        packets += beginOffer(to: friend, now: now, reading: nil)
        return packets
    }

    /// Stops finding; tells the friend. The state becomes idle.
    func stop(now: Date) -> [PrecisionPacket] {
        let packets = endActive(reason: .none)
        phase = .idle
        return packets
    }

    /// This app went to the background: ranging stops and the friend is told why.
    func appDidEnterBackground(now: Date) -> [PrecisionPacket] {
        isInBackground = true
        guard let friend = activeFriend else { return [] }
        let packets = endActive(reason: .inBackground)
        phase = .ended(friend: friend, availability: .unavailable(reason: .appInBackground))
        return packets
    }

    /// This app is in the foreground again: an attempt that the background ended starts over.
    func appDidBecomeActive(now: Date) -> [PrecisionPacket] {
        isInBackground = false
        guard case .ended(let friend, .unavailable(reason: .appInBackground)) = phase else { return [] }
        phase = .idle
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
        guard !isInBackground else { return decline(.inBackground) }
        // A late copy of an offer that lost the tie-break: not a new attempt.
        if supersededOffers.contains(where: { $0.friend == friend && $0.nonce == packet.sessionNonce }) {
            return []
        }

        var reusableToken: Data?
        switch phase {
        case .idle, .ended:
            break
        case .offering(let offering):
            guard offering.friend == friend else { return decline(.busy) }
            if packet.sessionNonce == offering.nonce { return [] }
            // Both offered at once: the smaller member ID keeps its offer.
            if me.rawValue < friend.rawValue {
                rememberSuperseded(friend: friend, nonce: packet.sessionNonce)
                return []
            }
            // Answer theirs with the token of our own offer: that session has not run yet.
            reusableToken = offering.localToken
        case .ranging(let ranging):
            guard ranging.friend == friend else { return decline(.busy) }
            if packet.sessionNonce == ranging.nonce {
                guard ranging.role == .answerer, reassembler.add(packet, now: now) != nil else { return [] }
                // The offerer did not get our answer: send it again.
                return ranging.answerParts
            }
            // A new nonce: the friend started over (its session ended). Accept it below.
        }

        guard let peerToken = reassembler.add(packet, now: now) else { return [] }
        return accept(offerFrom: friend, nonce: packet.sessionNonce, peerToken: peerToken, localToken: reusableToken, now: now)
    }

    private func accept(
        offerFrom friend: FriendID, nonce: UInt32, peerToken: Data, localToken: Data?, now: Date
    ) -> [PrecisionPacket] {
        let reading = currentReading(for: friend)
        restartPending = false
        guard let token = localToken ?? ranging.makeLocalToken(),
              let answer = PrecisionPacket.parts(from: me, to: friend, kind: .answer, sessionNonce: nonce, token: token),
              ranging.begin(peerToken: peerToken, cameraAssistance: cameraAssistance) else {
            ranging.stop()
            phase = .ended(friend: friend, availability: .unavailable(reason: .sessionFailed))
            Log.precision.error("could not accept an offer")
            return [.control(from: me, to: friend, kind: .decline, reason: .failed, sessionNonce: nonce)]
        }
        lastNonce = nonce
        phase = .ranging(Ranging(
            friend: friend, nonce: nonce, role: .answerer, answerParts: answer,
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
            ranging.stop()
            phase = .ended(friend: offering.friend, availability: .unavailable(reason: .sessionFailed))
            Log.precision.error("could not run against the answer")
            return [.control(from: me, to: offering.friend, kind: .stop, reason: .failed, sessionNonce: offering.nonce)]
        }
        phase = .ranging(Ranging(
            friend: offering.friend, nonce: offering.nonce, role: .offerer, answerParts: [],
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
        ranging.stop()
        restartPending = false
        phase = .ended(friend: friend, availability: .unavailable(reason: reason))
        Log.precision.info("friend ended the attempt")
        return []
    }

    // MARK: Ranging events

    func handle(_ event: PrecisionRangingEvent, now: Date) {
        guard !isInBackground, case .ranging(var current) = phase else {
            if case .invalidated = event, case .offering = phase, !isInBackground { restartPending = true }
            return
        }
        switch event {
        case .measurement(let distance, let direction):
            guard distance != nil || direction != nil, !restartPending else { return }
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
        case .peerLost, .suspended, .resumed:
            current.isMeasuring = false
        case .invalidated:
            current.isMeasuring = false
            restartPending = true
        }
        phase = .ranging(current)
    }

    // MARK: Time

    func tick(now: Date) -> [PrecisionPacket] {
        guard !isInBackground else { return [] }
        if restartPending, let friend = activeFriend {
            if let lastRestartAt, now.timeIntervalSince(lastRestartAt) < config.restartSpacing { return [] }
            guard restartsWithoutMeasurement < config.maxRestartsWithoutMeasurement else {
                let packets = endActive(reason: .failed)
                phase = .ended(friend: friend, availability: .unavailable(reason: .sessionFailed))
                Log.precision.error("ranging keeps failing; giving up")
                return packets
            }
            let reading = currentReading(for: friend)
            restartsWithoutMeasurement += 1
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
                phase = .ended(friend: offering.friend, availability: .unavailable(reason: .friendNotReachable))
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
                phase = .ended(friend: current.friend, availability: .unavailable(reason: .friendNotReachable))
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
        guard let token = ranging.makeLocalToken(),
              let parts = PrecisionPacket.parts(from: me, to: friend, kind: .offer, sessionNonce: nonce, token: token) else {
            ranging.stop()
            phase = .ended(friend: friend, availability: .unavailable(reason: .sessionFailed))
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
    /// The caller sets the next phase.
    private func endActive(reason: PrecisionPacket.Reason) -> [PrecisionPacket] {
        restartPending = false
        guard let friend = activeFriend, let nonce = activeNonce else { return [] }
        ranging.stop()
        phase = .idle
        return [.control(from: me, to: friend, kind: .stop, reason: reason, sessionNonce: nonce)]
    }

    private func rememberSuperseded(friend: FriendID, nonce: UInt32) {
        guard !supersededOffers.contains(where: { $0.friend == friend && $0.nonce == nonce }) else { return }
        supersededOffers.append((friend, nonce))
        if supersededOffers.count > Self.supersededOfferMemory { supersededOffers.removeFirst() }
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
