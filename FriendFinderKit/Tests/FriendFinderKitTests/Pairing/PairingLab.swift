import CryptoKit
import Foundation
@testable import FriendFinderKit

/// Deterministic keys for tests: the n-th call gives a different key, the same for the same seed.
final class PairingKeySource {
    private let seed: UInt64
    private var calls: UInt64 = 0

    init(seed: UInt64) { self.seed = seed }

    func next() -> Curve25519.KeyAgreement.PrivateKey {
        calls += 1
        var generator = SplitMix64(seed: seed &* 0x9E37_79B9_7F4A_7C15 &+ calls)
        var bytes = Data()
        for _ in 0..<4 {
            var value = generator.next()
            withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
        }
        return try! Curve25519.KeyAgreement.PrivateKey(rawRepresentation: bytes)
    }
}

let pairingStart = Date(timeIntervalSince1970: 1_797_076_800)

func pairingInvite(name: String = "Mihai") -> GroupInvite {
    GroupInvite(key: CryptoFixtures.groupKey, inviterName: name)
}

func makeInviter(
    seed: UInt64, name: String = "Mihai", invite: GroupInvite = pairingInvite(), config: PairingConfig = .standard
) -> PairingSession {
    let keys = PairingKeySource(seed: seed)
    return PairingSession(
        mode: .inviter(invite: invite), displayName: name, config: config,
        random: SplitMix64(seed: seed &* 2 &+ 1), makeKey: { keys.next() }
    )
}

func makeJoiner(
    seed: UInt64, name: String = "Ana", isInGroup: Bool = false, config: PairingConfig = .standard
) -> PairingSession {
    let keys = PairingKeySource(seed: seed)
    return PairingSession(
        mode: .joiner(isInGroup: isInGroup), displayName: name, config: config,
        random: SplitMix64(seed: seed &* 2 &+ 1), makeKey: { keys.next() }
    )
}

/// Two sessions joined by a wire that delivers each packet exactly once, in order, unless a
/// `tamper` hook changes that. Nothing is sent again unless a test calls `tick`.
final class PairingLab {
    enum Side { case inviter, joiner }

    let inviter: PairingSession
    let joiner: PairingSession
    var now = pairingStart
    /// How each session names the link to the other phone.
    let inviterSeesJoiner = PairingPeer(rawValue: 0xB0)
    let joinerSeesInviter = PairingPeer(rawValue: 0xA0)

    /// Every packet that was sent, in order, with who sent it (before any tampering).
    private(set) var sent: [(from: Side, payload: Data)] = []
    /// Called with the index in `sent`, the sender and the packet; returns what to deliver instead.
    var tamper: ((Int, Side, Data) -> [Data])?

    private var queue: [(from: Side, payload: Data)] = []

    init(inviter: PairingSession, joiner: PairingSession) {
        self.inviter = inviter
        self.joiner = joiner
    }

    convenience init(seed: UInt64 = 1, joinerInGroup: Bool = false) {
        self.init(
            inviter: makeInviter(seed: seed),
            joiner: makeJoiner(seed: seed &+ 1000, isInGroup: joinerInGroup)
        )
    }

    func session(_ side: Side) -> PairingSession { side == .inviter ? inviter : joiner }

    func enqueue(_ outgoing: [PairingOutgoing], from side: Side) {
        for packet in outgoing { queue.append((side, packet.payload)) }
    }

    func drain() {
        while !queue.isEmpty {
            let (side, payload) = queue.removeFirst()
            let index = sent.count
            sent.append((side, payload))
            let delivered = tamper?(index, side, payload) ?? [payload]
            for item in delivered { deliver(item, from: side) }
        }
    }

    private func deliver(_ payload: Data, from side: Side) {
        switch side {
        case .inviter:
            enqueue(joiner.receive(payload, from: joinerSeesInviter, now: now), from: .joiner)
        case .joiner:
            enqueue(inviter.receive(payload, from: inviterSeesJoiner, now: now), from: .inviter)
        }
    }

    func start() {
        enqueue(inviter.start(now: now), from: .inviter)
        enqueue(joiner.start(now: now), from: .joiner)
        drain()
    }

    /// Two readings half a second apart: the phone answers once the candidate was alone near
    /// for `lockSettle`.
    func near(_ side: Side, _ proximity: PairingProximity = .uwb(distanceMeters: 0.1)) {
        let peer = side == .inviter ? inviterSeesJoiner : joinerSeesInviter
        enqueue(session(side).updateProximity(proximity, peer: peer, now: now), from: side)
        drain()
        advance(PairingConfig.standard.lockSettle)
        enqueue(session(side).updateProximity(proximity, peer: peer, now: now), from: side)
        drain()
    }

    func bothNear() {
        near(.inviter)
        near(.joiner)
    }

    func tap(_ side: Side) {
        enqueue(session(side).userConfirmedCode(now: now), from: side)
        drain()
    }

    func tick(_ side: Side) {
        enqueue(session(side).tick(now: now), from: side)
        drain()
    }

    func tickBoth() {
        enqueue(inviter.tick(now: now), from: .inviter)
        enqueue(joiner.tick(now: now), from: .joiner)
        drain()
    }

    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

    /// start, both near, both tap (inviter first), no resends.
    func runToTheEnd() {
        start()
        bothNear()
        tap(.inviter)
        tap(.joiner)
    }

    /// After a run: moves 61 s on and ticks both so that a stalled pairing times out.
    func letItTimeOut() {
        advance(61)
        tickBoth()
    }
}

/// The kind of a packet, for assertions on what was sent.
func pairingKind(_ payload: Data) -> UInt8? {
    payload.count >= 2 ? payload[payload.startIndex + 1] : nil
}

enum PairingKindByte {
    static let hello: UInt8 = 1
    static let reveal: UInt8 = 2
    static let confirm: UInt8 = 3
    static let invite: UInt8 = 4
    static let cancel: UInt8 = 5
    static let ack: UInt8 = 6
}

extension PairingPhase {
    var shownCode: String? {
        if case let .showingCode(code, _) = self { return code }
        return nil
    }

    var isFailed: Bool {
        if case .failed = self { return true }
        return false
    }
}
