import CryptoKit
import Foundation

/// The "join by bringing two phones together" state machine for ONE phone (docs/WIRE_FORMAT.md
/// section 16, DECISIONS 62). Pure: no timers, no I/O, no logging. The engine owns it on its
/// queue, passes the time to every call, sends what the calls return, and feeds it what arrives.
///
/// Not thread-safe. Nothing here logs: names, keys, invites and packet bytes never leave it
/// except as the values returned.
///
/// The exchange, with the inviter `I` and the joiner `J`, both in their mode:
///
/// 1. `hello`: each phone beacons `role`, its name and a COMMITMENT to its ephemeral X25519 key
///    and a random nonce. The key and nonce are not shown yet. (Without the commitment, a man
///    in the middle that sees both hellos could try keys until both phones show the same four
///    digits; with it, he must fix his keys before he learns the real ones.)
/// 2. When exactly one candidate of the opposite role is near (see `PairingConfig`), the phone
///    locks on it and sends `reveal` (key and nonce). A reveal that does not match the earlier
///    commitment is ignored.
/// 3. With both reveals, each phone derives the same transcript hash, the same four digits and,
///    from the X25519 secret, a confirm key and an invite key. The screens show the digits.
/// 4. Each person looks at the OTHER phone and taps "E același cod" (`userConfirmedCode`): the
///    phone sends `confirm`, an HMAC under the confirm key over the transcript. A person who
///    sees different digits taps "Nu e același cod" (`userRejectedCode`): `cancel`.
/// 5. Only when it has tapped AND holds the joiner's valid confirm, the inviter sends `invite`:
///    the group invite text sealed with ChaChaPoly under the invite key, bound to the packet
///    header and the transcript. The joiner opens it only after it has tapped and holds the
///    inviter's valid confirm. It answers `ack`.
///
/// Anything that does not belong (undecodable, another exchange, wrong state, bad MAC, box that
/// does not open) is ignored, not fatal. A nearby phone can still end an attempt (a second phone
/// held close ends it as `severalNearby`, and an attacker's cancel makes this phone start over,
/// which is limited by `PairingConfig.maxRestarts`), but it can never make one succeed: no invite
/// is sent or opened without both people's confirmation of the same four digits.
final class PairingSession {
    enum Mode {
        /// This phone is in a group and offers `invite`.
        case inviter(invite: GroupInvite)
        /// `isInGroup`: the engine will have to leave that group first.
        case joiner(isInGroup: Bool)

        var role: PairingRole {
            switch self {
            case .inviter: return .inviter
            case .joiner: return .joiner
            }
        }
    }

    // MARK: State

    private struct Hello {
        var role: PairingRole
        var commitment: Data
        var name: String
        var at: Date
    }

    private struct PeerRecord {
        var lastSeen: Date
        var uwb: (meters: Double, at: Date)?
        var rssi: (dBm: Int, at: Date)?
        var rssiNearSince: Date?
        var hello: Hello?
        /// A reveal that matches `hello.commitment`, kept until this phone locks on the peer.
        var reveal: (publicKey: Data, nonce: Data)?
        var ignoredUntil: Date?
    }

    private struct Ephemeral {
        let privateKey: SecretBytes
        let side: PairingSide
        let commitment: Data
    }

    private struct Established {
        let transcript: Data
        let code: String
        let keys: PairingCrypto.Keys
    }

    private struct Locked {
        let peer: PairingPeer
        let peerHello: Hello
        let session: Data
        let lockedAt: Date
        var established: Established?
        var myConfirmed = false
        var peerConfirmed = false
        var confirmPayload: Data?
        var invitePayload: Data?
        var awaySince: Date?
    }

    private enum Pending {
        case invited(joinerName: String)
        case invite(text: SecretBytes, replacesGroup: Bool)
    }

    let role: PairingRole
    /// Joiner only. The invite of an inviter is copied into `inviteText` and not kept as a value.
    private let joinerIsInGroup: Bool
    private(set) var phase: PairingPhase = .idle
    /// Packets dropped because they did not decode. A count only, for diagnostics.
    private(set) var undecodablePacketCount = 0

    private let config: PairingConfig
    private let name: String
    private var random: any RandomNumberGenerator
    private let makeKey: () -> Curve25519.KeyAgreement.PrivateKey

    private var started = false
    private var deadline = Date.distantFuture
    private var nextResend = Date.distantPast
    private var own: Ephemeral
    private var peers: [PairingPeer: PeerRecord] = [:]
    private var locked: Locked?
    /// The one candidate that has been alone near since `since`, while searching.
    private var soleNear: (peer: PairingPeer, since: Date)?
    private var inviteText: SecretBytes?
    private var pending: Pending?
    private var farewell: [PairingOutgoing] = []
    private var farewellUntil = Date.distantPast
    /// How many times this mode started over with a fresh key after revealing the old one.
    private var restarts = 0

    /// - Parameters:
    ///   - displayName: shown on the other phone. Normalised and cut to 24 bytes.
    ///   - random: source of the nonces; the system's by default.
    ///   - makeKey: source of the ephemeral X25519 key, called again when the phone starts
    ///     over with a fresh key; a new random key by default.
    init(
        mode: Mode,
        displayName: String,
        config: PairingConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator(),
        makeKey: @escaping () -> Curve25519.KeyAgreement.PrivateKey = { Curve25519.KeyAgreement.PrivateKey() }
    ) {
        self.role = mode.role
        if case let .joiner(isInGroup) = mode { joinerIsInGroup = isInGroup } else { joinerIsInGroup = false }
        self.config = config
        self.name = PairingPacket.normalisedName(displayName)
        self.random = random
        self.makeKey = makeKey
        self.own = Self.makeEphemeral(name: name, role: mode.role, random: &self.random, makeKey: makeKey)
        if case let .inviter(invite) = mode {
            inviteText = SecretBytes(Data(invite.qrPayload.utf8))
        }
    }

    deinit { wipeSecrets() }

    var isFinished: Bool {
        switch phase {
        case .done, .failed: return true
        default: return false
        }
    }

    /// `true` once nothing secret is left in this session's own memory: the ephemeral key, the
    /// derived keys and the invite text are overwritten. (A joiner's received invite is kept
    /// until `takeOutcome()`.)
    var secretsAreWiped: Bool {
        own.privateKey.isWiped && (inviteText?.isWiped ?? true) && locked == nil
    }

    // MARK: Engine calls

    /// Opens the mode. Returns the first beacon. Does nothing if already started.
    func start(now: Date) -> [PairingOutgoing] {
        guard !started else { return [] }
        started = true
        deadline = now.addingTimeInterval(config.sessionTimeout)
        nextResend = now.addingTimeInterval(config.resendInterval)
        phase = .searching
        return [helloOutgoing()]
    }

    /// Call about once a second, and whenever the engine wants repeats and timeouts handled.
    func tick(now: Date) -> [PairingOutgoing] {
        guard started else { return [] }
        if isFinished { return farewellFrames(now: now) }
        if let out = timeoutIfDue(now: now) { return out }
        prunePeers(now: now)
        var out = evaluate(now: now)
        guard !isFinished else { return out }
        if now >= nextResend {
            nextResend = now.addingTimeInterval(config.resendInterval)
            out += resendFrames()
        }
        refreshPhase(now: now)
        return out
    }

    /// A reading for the link `peer`. Feed one whenever one is available, about once a second.
    func updateProximity(_ proximity: PairingProximity, peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard started, !isFinished else { return [] }
        if let out = timeoutIfDue(now: now) { return out }
        var record = record(for: peer, now: now)
        switch proximity {
        case .unknown, .far:
            record.uwb = nil
            record.rssi = nil
            record.rssiNearSince = nil
        case let .uwb(meters):
            record.uwb = meters.isFinite && meters >= 0 ? (meters, now) : nil
        case let .rssi(dBm):
            // CoreBluetooth reports 127 when the reading is unavailable; real values are <= 0.
            if (-127...0).contains(dBm) {
                if let previous = record.rssi, now.timeIntervalSince(previous.at) > config.readingFreshness {
                    record.rssiNearSince = nil
                }
                record.rssi = (dBm, now)
                if dBm >= config.nearRSSI {
                    record.rssiNearSince = record.rssiNearSince ?? now
                } else {
                    record.rssiNearSince = nil
                }
            } else {
                record.rssi = nil
                record.rssiNearSince = nil
            }
        }
        peers[peer] = record
        let out = evaluate(now: now)
        if !isFinished { refreshPhase(now: now) }
        return out
    }

    /// The payload of a received `0x20` frame, from the link `peer`.
    func receive(_ payload: Data, from peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard started, !isFinished else { return [] }
        if let out = timeoutIfDue(now: now) { return out }
        guard let packet = try? PairingPacket(decoding: payload) else {
            undecodablePacketCount += 1
            return []
        }
        var record = record(for: peer, now: now)
        record.lastSeen = now
        peers[peer] = record

        var out: [PairingOutgoing] = []
        switch packet {
        case let .hello(helloRole, commitment, helloName):
            handleHello(role: helloRole, commitment: commitment, name: helloName, peer: peer, now: now)
        case let .reveal(revealRole, session, publicKey, nonce):
            out = handleReveal(role: revealRole, session: session, publicKey: publicKey, nonce: nonce, peer: peer, now: now)
        case let .confirm(confirmRole, session, mac):
            out = handleConfirm(role: confirmRole, session: session, mac: mac, peer: peer, now: now)
        case let .invite(session, sealed):
            out = handleInvite(session: session, sealed: sealed, peer: peer, now: now)
        case let .ack(session, mac):
            out = handleAck(session: session, mac: mac, peer: peer, now: now)
        case let .cancel(cancelRole, session, reason, mac):
            out = handleCancel(role: cancelRole, session: session, reason: reason, mac: mac, peer: peer, now: now)
        }
        if !isFinished {
            out += evaluate(now: now)
            if !isFinished { refreshPhase(now: now) }
        }
        return out
    }

    /// The person tapped "E același cod". Only acts in `showingCode`.
    func userConfirmedCode(now: Date) -> [PairingOutgoing] {
        guard started, !isFinished else { return [] }
        if let out = timeoutIfDue(now: now) { return out }
        refreshPhase(now: now)
        guard case .showingCode = phase, var current = locked, let established = current.established else {
            return []
        }
        let mac = PairingCrypto.mac(
            key: established.keys.confirm, purpose: .confirm, role: role, transcript: established.transcript
        )
        let packet = PairingPacket.confirm(role: role, session: current.session, mac: mac)
        guard let payload = try? packet.encoded() else { return [] }
        current.myConfirmed = true
        current.confirmPayload = payload
        locked = current
        nextResend = now.addingTimeInterval(config.resendInterval)
        phase = .waitingForOther
        return [outgoing(payload, to: current.peer)] + progress(now: now)
    }

    /// The person tapped "Nu e același cod". Ends the pairing and tells the other phone. Only
    /// acts once a code was available.
    func userRejectedCode(now: Date) -> [PairingOutgoing] {
        guard started, !isFinished else { return [] }
        if let out = timeoutIfDue(now: now) { return out }
        guard let current = locked, current.established != nil, !current.myConfirmed else { return [] }
        return finish(.failed(.codeRejected), cancel: .codeMismatch, now: now)
    }

    /// The person closed the mode.
    func cancel(now: Date) -> [PairingOutgoing] {
        guard started, !isFinished else { return [] }
        return finish(.failed(.cancelled), cancel: .cancelled, now: now)
    }

    /// The result, once. `nil` before `done` and after it was taken.
    func takeOutcome() -> PairingOutcome? {
        defer { pending = nil }
        switch pending {
        case .none:
            return nil
        case let .invited(joinerName):
            return .invited(joinerName: joinerName)
        case let .invite(text, replacesGroup):
            defer { text.wipe() }
            guard let invite = try? GroupInvite(qrPayload: String(decoding: text.data, as: UTF8.self)) else {
                return nil
            }
            return replacesGroup ? .replaceGroup(invite) : .join(invite)
        }
    }

    // MARK: Hello

    private func handleHello(role helloRole: PairingRole, commitment: Data, name helloName: String, peer: PairingPeer, now: Date) {
        guard helloRole == role.opposite, var record = peers[peer] else { return }
        if record.hello?.commitment != commitment { record.reveal = nil }
        record.hello = Hello(role: helloRole, commitment: commitment, name: helloName, at: now)
        peers[peer] = record
    }

    // MARK: Reveal

    private func handleReveal(
        role revealRole: PairingRole, session: Data, publicKey: Data, nonce: Data, peer: PairingPeer, now: Date
    ) -> [PairingOutgoing] {
        guard revealRole == role.opposite, var record = peers[peer], let hello = record.hello,
              hello.role == revealRole,
              session == sessionID(peerCommitment: hello.commitment),
              publicKey != own.side.publicKey
        else { return [] }
        let side = PairingSide(publicKey: publicKey, nonce: nonce, name: Data(hello.name.utf8))
        // The reveal must be what the hello committed to.
        guard PairingCrypto.commitment(role: revealRole, side: side) == hello.commitment else { return [] }

        guard let current = locked else {
            record.reveal = (publicKey, nonce)
            peers[peer] = record
            return []
        }
        guard current.peer == peer, current.established == nil, current.peerHello.commitment == hello.commitment else {
            return []
        }
        establish(peerSide: side, now: now)
        return []
    }

    /// Derives the transcript, the code and the keys. Leaves `locked` unchanged on failure.
    private func establish(peerSide: PairingSide, now: Date) {
        guard var current = locked, current.established == nil,
              let privateKey = try? own.privateKey.withBytes({ try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: $0) }),
              let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerSide.publicKey),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: peerKey)
        else { return }
        let inviterSide = role == .inviter ? own.side : peerSide
        let joinerSide = role == .joiner ? own.side : peerSide
        let transcript = PairingCrypto.transcript(inviter: inviterSide, joiner: joinerSide)
        guard let keys = PairingCrypto.deriveKeys(
            secret: secret, inviterNonce: inviterSide.nonce, joinerNonce: joinerSide.nonce, transcript: transcript
        ) else { return }
        current.established = Established(
            transcript: transcript, code: PairingCrypto.code(transcript: transcript), keys: keys
        )
        locked = current
    }

    // MARK: Confirm, invite, ack, cancel

    /// The locked exchange with keys, when `peer` and `session` are its.
    private func exchange(peer: PairingPeer, session: Data) -> (locked: Locked, established: Established)? {
        guard let current = locked, current.peer == peer, current.session == session,
              let established = current.established
        else { return nil }
        return (current, established)
    }

    private func handleConfirm(role confirmRole: PairingRole, session: Data, mac: Data, peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard confirmRole == role.opposite, let (found, established) = exchange(peer: peer, session: session),
              PairingCrypto.isValidMac(
                mac, key: established.keys.confirm, purpose: .confirm, role: confirmRole,
                transcript: established.transcript)
        else { return [] }
        var current = found
        current.peerConfirmed = true
        locked = current
        return progress(now: now)
    }

    /// After anything changed: the inviter sends the invite once both people confirmed.
    private func progress(now: Date) -> [PairingOutgoing] {
        guard role == .inviter, var current = locked, let established = current.established,
              current.myConfirmed, current.peerConfirmed, current.invitePayload == nil,
              let text = inviteText
        else { return [] }
        let nonce = randomBytes(PairingPacket.sealedNonceSize)
        guard let sealed = PairingCrypto.sealInvite(
                text: text.data, key: established.keys.invite, nonce: nonce,
                session: current.session, transcript: established.transcript),
              let payload = try? PairingPacket.invite(session: current.session, sealed: sealed).encoded()
        else { return finish(.failed(.protocolError), cancel: .failed, now: now) }
        current.invitePayload = payload
        locked = current
        nextResend = now.addingTimeInterval(config.resendInterval)
        return [outgoing(payload, to: current.peer)]
    }

    private func handleInvite(session: Data, sealed: Data, peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard role == .joiner,
              let (current, established) = exchange(peer: peer, session: session),
              current.myConfirmed, current.peerConfirmed,
              let text = PairingCrypto.openInvite(
                sealed: sealed, key: established.keys.invite, session: session, transcript: established.transcript)
        else { return [] }
        // From here the sender is authenticated, and both people confirmed.
        guard let string = String(data: text, encoding: .utf8), (try? GroupInvite(qrPayload: string)) != nil else {
            return finish(.failed(.protocolError), cancel: .failed, now: now)
        }
        let mac = PairingCrypto.mac(
            key: established.keys.confirm, purpose: .ack, role: .joiner, transcript: established.transcript
        )
        let ack = (try? PairingPacket.ack(session: current.session, mac: mac).encoded())
            .map { [outgoing($0, to: current.peer)] } ?? []
        pending = .invite(text: SecretBytes(text), replacesGroup: joinerIsInGroup)
        return succeed(farewell: ack, now: now)
    }

    private func handleAck(session: Data, mac: Data, peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard role == .inviter, let (current, established) = exchange(peer: peer, session: session),
              current.invitePayload != nil,
              PairingCrypto.isValidMac(
                mac, key: established.keys.confirm, purpose: .ack, role: .joiner, transcript: established.transcript)
        else { return [] }
        pending = .invited(joinerName: current.peerHello.name)
        return succeed(farewell: [], now: now)
    }

    private func handleCancel(
        role cancelRole: PairingRole, session: Data, reason: PairingCancelReason, mac: Data,
        peer: PairingPeer, now: Date
    ) -> [PairingOutgoing] {
        guard cancelRole == role.opposite, let current = locked, current.peer == peer, current.session == session
        else { return [] }
        guard let established = current.established else {
            // Before the keys exist a cancel cannot be authenticated, so it only makes this
            // phone forget the candidate and start over with a fresh key.
            return rotate(ignoring: peer, now: now)
        }
        guard PairingCrypto.isValidMac(
            mac, key: established.keys.confirm, purpose: .cancel, role: cancelRole,
            extra: Data([reason.rawValue]), transcript: established.transcript)
        else { return [] }
        let failure: PairingFailure = reason == .codeMismatch ? .peerSawDifferentCode : .peerCancelled
        return finish(.failed(failure), cancel: nil, now: now)
    }

    // MARK: Proximity and candidates

    private func record(for peer: PairingPeer, now: Date) -> PeerRecord {
        if let existing = peers[peer] { return existing }
        if peers.count >= config.maxTrackedPeers {
            let victim = peers
                .filter { $0.key != locked?.peer }
                .min { $0.value.lastSeen < $1.value.lastSeen }?.key
            if let victim { peers[victim] = nil }
        }
        return PeerRecord(lastSeen: now)
    }

    private func prunePeers(now: Date) {
        for (peer, record) in peers where peer != locked?.peer && now.timeIntervalSince(record.lastSeen) > 30 {
            peers[peer] = nil
        }
    }

    /// Near right now, strictly: UWB at most 0.3 m, or (without a fresh UWB reading) RSSI at
    /// least -45 dBm for a full second.
    private func isNear(_ peer: PairingPeer, now: Date) -> Bool {
        guard let record = peers[peer] else { return false }
        if let uwb = record.uwb, now.timeIntervalSince(uwb.at) <= config.readingFreshness {
            return uwb.meters <= config.nearDistanceMeters
        }
        if let rssi = record.rssi, now.timeIntervalSince(rssi.at) <= config.readingFreshness,
           let since = record.rssiNearSince {
            return rssi.dBm >= config.nearRSSI && now.timeIntervalSince(since) >= config.rssiSustain
        }
        return false
    }

    /// Near at this instant, without waiting for the RSSI to be sustained: used to refuse when
    /// a second phone is close.
    private func isNearAtAll(_ record: PeerRecord, now: Date) -> Bool {
        if let uwb = record.uwb, now.timeIntervalSince(uwb.at) <= config.readingFreshness {
            return uwb.meters <= config.nearDistanceMeters
        }
        if let rssi = record.rssi, now.timeIntervalSince(rssi.at) <= config.readingFreshness {
            return rssi.dBm >= config.nearRSSI
        }
        return false
    }

    private func isCandidate(_ record: PeerRecord, now: Date) -> Bool {
        guard let hello = record.hello, hello.role == role.opposite,
              now.timeIntervalSince(hello.at) <= config.candidateLifetime
        else { return false }
        // A candidate that is being ignored, but has revealed its key for this phone's current
        // key, wants this phone: it is let in at once.
        if record.reveal != nil { return true }
        return record.ignoredUntil.map { now >= $0 } ?? true
    }

    private func evaluate(now: Date) -> [PairingOutgoing] {
        guard !isFinished else { return [] }
        if locked == nil { return evaluateSearching(now: now) }
        return evaluateLocked(now: now)
    }

    private func evaluateSearching(now: Date) -> [PairingOutgoing] {
        let near = peers.filter { isCandidate($0.value, now: now) && isNearAtAll($0.value, now: now) }
        if near.count >= 2 {
            return finish(.failed(.severalNearby), cancel: nil, now: now)
        }
        guard let candidate = near.first, isNear(candidate.key, now: now) else {
            soleNear = nil
            return []
        }
        if soleNear?.peer != candidate.key { soleNear = (candidate.key, now) }
        guard let since = soleNear?.since, now.timeIntervalSince(since) >= config.lockSettle else { return [] }
        soleNear = nil
        return lock(onto: candidate.key, now: now)
    }

    private func evaluateLocked(now: Date) -> [PairingOutgoing] {
        guard let current = locked else { return [] }
        if current.established == nil, now.timeIntervalSince(current.lockedAt) >= config.revealWait {
            return rotate(ignoring: current.peer, now: now)
        }
        guard !current.myConfirmed else { return [] }
        var updated = current
        if isNear(current.peer, now: now) {
            updated.awaySince = nil
        } else if let since = current.awaySince {
            if now.timeIntervalSince(since) >= config.awayGrace {
                return finish(.failed(.movedAway), cancel: .movedAway, now: now)
            }
        } else {
            updated.awaySince = now
        }
        locked = updated
        return []
    }

    private func lock(onto peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        guard let record = peers[peer], let hello = record.hello else { return [] }
        let session = sessionID(peerCommitment: hello.commitment)
        locked = Locked(peer: peer, peerHello: hello, session: session, lockedAt: now)
        phase = .foundCandidate(name: hello.name)
        nextResend = now.addingTimeInterval(config.resendInterval)
        if let reveal = record.reveal {
            establish(
                peerSide: PairingSide(publicKey: reveal.publicKey, nonce: reveal.nonce, name: Data(hello.name.utf8)),
                now: now
            )
        }
        return [revealOutgoing(to: peer, session: session)].compactMap { $0 }
    }

    /// Forgets the locked candidate and starts over with a fresh key and nonce, so that nothing
    /// revealed to the earlier candidate is ever reused. Returns the new beacon.
    private func rotate(ignoring peer: PairingPeer, now: Date) -> [PairingOutgoing] {
        // This phone's key was already revealed to the candidate that is being dropped. A starting
        // over that nobody sees would let someone between the phones compute the code, find it
        // unfit and try again with a new key, as often as they like: so it is limited, and when
        // the limit is spent the mode ends where the person can see it.
        guard restarts < config.maxRestarts else {
            return finish(.failed(.interrupted), cancel: nil, now: now)
        }
        restarts += 1
        locked?.established?.keys.confirm.wipe()
        locked?.established?.keys.invite.wipe()
        locked = nil
        own.privateKey.wipe()
        own = Self.makeEphemeral(name: name, role: role, random: &random, makeKey: makeKey)
        for key in Array(peers.keys) {
            peers[key]?.reveal = nil
        }
        peers[peer]?.ignoredUntil = now.addingTimeInterval(config.ignoreWithdrawn)
        soleNear = nil
        phase = .searching
        nextResend = now.addingTimeInterval(config.resendInterval)
        return [helloOutgoing()]
    }

    // MARK: Phase

    private func refreshPhase(now: Date) {
        guard !isFinished else { return }
        guard let current = locked else {
            phase = .searching
            return
        }
        if current.myConfirmed {
            phase = .waitingForOther
        } else if let established = current.established, isNear(current.peer, now: now) {
            phase = .showingCode(code: established.code, name: current.peerHello.name)
        } else {
            phase = .foundCandidate(name: current.peerHello.name)
        }
    }

    // MARK: Finishing

    private func timeoutIfDue(now: Date) -> [PairingOutgoing]? {
        guard !isFinished, now >= deadline else { return nil }
        return finish(.failed(.timedOut), cancel: .timedOut, now: now)
    }

    /// Ends in `.failed`. Sends a cancel to the locked candidate unless `cancel` is nil.
    private func finish(_ failed: PairingPhase, cancel reason: PairingCancelReason?, now: Date) -> [PairingOutgoing] {
        var frames: [PairingOutgoing] = []
        if let reason, let current = locked {
            let mac = current.established.map {
                PairingCrypto.mac(
                    key: $0.keys.confirm, purpose: .cancel, role: role, extra: Data([reason.rawValue]),
                    transcript: $0.transcript)
            } ?? Data(count: PairingPacket.macSize)
            if let payload = try? PairingPacket.cancel(
                role: role, session: current.session, reason: reason, mac: mac).encoded() {
                frames = [outgoing(payload, to: current.peer)]
            }
        }
        phase = failed
        beginFarewell(frames, now: now)
        wipeSecrets()
        return frames
    }

    private func succeed(farewell frames: [PairingOutgoing], now: Date) -> [PairingOutgoing] {
        phase = .done
        beginFarewell(frames, now: now)
        wipeSecrets()
        return frames
    }

    private func beginFarewell(_ frames: [PairingOutgoing], now: Date) {
        farewell = frames
        farewellUntil = now.addingTimeInterval(config.farewellDuration)
        nextResend = now.addingTimeInterval(config.resendInterval)
    }

    private func farewellFrames(now: Date) -> [PairingOutgoing] {
        guard !farewell.isEmpty, now < farewellUntil, now >= nextResend else { return [] }
        nextResend = now.addingTimeInterval(config.resendInterval)
        return farewell
    }

    private func wipeSecrets() {
        own.privateKey.wipe()
        inviteText?.wipe()
        locked?.established?.keys.confirm.wipe()
        locked?.established?.keys.invite.wipe()
        locked = nil
        peers = [:]
    }

    // MARK: Frames

    private func helloOutgoing() -> PairingOutgoing {
        let packet = PairingPacket.hello(role: role, commitment: own.commitment, name: name)
        return PairingOutgoing(payload: (try? packet.encoded()) ?? Data(), destination: .allLinks)
    }

    private func revealOutgoing(to peer: PairingPeer, session: Data) -> PairingOutgoing? {
        let packet = PairingPacket.reveal(
            role: role, session: session, publicKey: own.side.publicKey, nonce: own.side.nonce
        )
        return (try? packet.encoded()).map { outgoing($0, to: peer) }
    }

    private func outgoing(_ payload: Data, to peer: PairingPeer) -> PairingOutgoing {
        PairingOutgoing(payload: payload, destination: .peer(peer))
    }

    /// What is sent again every second until the next step arrives.
    private func resendFrames() -> [PairingOutgoing] {
        guard let current = locked else { return [helloOutgoing()] }
        var frames: [PairingOutgoing] = []
        // Until the keys exist the other phone may still be waiting to see this one near: it
        // answers only a phone whose hello it heard in the last seconds, so the hello goes on.
        if current.established == nil { frames.append(helloOutgoing()) }
        if !current.peerConfirmed, let reveal = revealOutgoing(to: current.peer, session: current.session) {
            frames.append(reveal)
        }
        if let confirm = current.confirmPayload { frames.append(outgoing(confirm, to: current.peer)) }
        if let invite = current.invitePayload { frames.append(outgoing(invite, to: current.peer)) }
        return frames
    }

    private func sessionID(peerCommitment: Data) -> Data {
        PairingCrypto.sessionID(
            inviterCommitment: role == .inviter ? own.commitment : peerCommitment,
            joinerCommitment: role == .joiner ? own.commitment : peerCommitment
        )
    }

    // MARK: Randomness

    private static func makeEphemeral(
        name: String, role: PairingRole, random: inout any RandomNumberGenerator,
        makeKey: () -> Curve25519.KeyAgreement.PrivateKey
    ) -> Ephemeral {
        let key = makeKey()
        let side = PairingSide(
            publicKey: key.publicKey.rawRepresentation,
            nonce: randomBytes(PairingPacket.nonceSize, from: &random),
            name: Data(name.utf8)
        )
        return Ephemeral(
            privateKey: SecretBytes(key.rawRepresentation),
            side: side,
            commitment: PairingCrypto.commitment(role: role, side: side)
        )
    }

    private func randomBytes(_ count: Int) -> Data {
        Self.randomBytes(count, from: &random)
    }

    private static func randomBytes(_ count: Int, from generator: inout any RandomNumberGenerator) -> Data {
        var bytes = Data()
        while bytes.count < count {
            var value = generator.next()
            withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
        }
        return Data(bytes.prefix(count))
    }
}
