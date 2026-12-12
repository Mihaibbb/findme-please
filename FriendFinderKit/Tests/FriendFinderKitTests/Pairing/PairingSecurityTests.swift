import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

/// A scripted other phone, built straight from `PairingCrypto`, that can also misbehave.
final class ScriptedPeer {
    let role: PairingRole
    let privateKey: Curve25519.KeyAgreement.PrivateKey?
    let side: PairingSide
    let commitment: Data
    private(set) var transcript: Data?
    private(set) var keys: PairingCrypto.Keys?

    /// `publicKey` overrides the key that is committed to and revealed (for a key nobody holds).
    init(role: PairingRole, seed: UInt64, name: String = "Eve", publicKey: Data? = nil) {
        self.role = role
        let key = PairingKeySource(seed: seed).next()
        privateKey = key
        var generator = SplitMix64(seed: seed)
        var nonce = Data()
        for _ in 0..<2 {
            var value = generator.next()
            withUnsafeBytes(of: &value) { nonce.append(contentsOf: $0) }
        }
        side = PairingSide(publicKey: publicKey ?? key.publicKey.rawRepresentation, nonce: nonce, name: Data(name.utf8))
        commitment = PairingCrypto.commitment(role: role, side: side)
    }

    var helloPayload: Data {
        try! PairingPacket.hello(role: role, commitment: commitment, name: String(decoding: side.name, as: UTF8.self)).encoded()
    }

    func session(otherCommitment: Data) -> Data {
        role == .inviter
            ? PairingCrypto.sessionID(inviterCommitment: commitment, joinerCommitment: otherCommitment)
            : PairingCrypto.sessionID(inviterCommitment: otherCommitment, joinerCommitment: commitment)
    }

    func revealPayload(otherCommitment: Data, publicKey: Data? = nil, nonce: Data? = nil) -> Data {
        try! PairingPacket.reveal(
            role: role, session: session(otherCommitment: otherCommitment),
            publicKey: publicKey ?? side.publicKey, nonce: nonce ?? side.nonce
        ).encoded()
    }

    /// Computes the transcript and keys after seeing the other side's reveal. `false` if the
    /// key agreement fails.
    @discardableResult
    func learn(other: PairingSide) -> Bool {
        guard let privateKey,
              let peerKey = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: other.publicKey),
              let secret = try? privateKey.sharedSecretFromKeyAgreement(with: peerKey)
        else { return false }
        let inviter = role == .inviter ? side : other
        let joiner = role == .joiner ? side : other
        let transcript = PairingCrypto.transcript(inviter: inviter, joiner: joiner)
        guard let keys = PairingCrypto.deriveKeys(
            secret: secret, inviterNonce: inviter.nonce, joinerNonce: joiner.nonce, transcript: transcript
        ) else { return false }
        self.transcript = transcript
        self.keys = keys
        return true
    }

    var code: String { PairingCrypto.code(transcript: transcript!) }

    func confirmPayload(session: Data) -> Data {
        let mac = PairingCrypto.mac(key: keys!.confirm, purpose: .confirm, role: role, transcript: transcript!)
        return try! PairingPacket.confirm(role: role, session: session, mac: mac).encoded()
    }

    func invitePayload(text: String, session: Data, key: SecretBytes? = nil) -> Data {
        let sealed = PairingCrypto.sealInvite(
            text: Data(text.utf8), key: key ?? keys!.invite, nonce: Data(repeating: 7, count: 12),
            session: session, transcript: transcript!)!
        return try! PairingPacket.invite(session: session, sealed: sealed).encoded()
    }

    func ackPayload(session: Data) -> Data {
        let mac = PairingCrypto.mac(key: keys!.confirm, purpose: .ack, role: .joiner, transcript: transcript!)
        return try! PairingPacket.ack(session: session, mac: mac).encoded()
    }
}

private let link = PairingPeer(rawValue: 0xE0)
private func at(_ seconds: TimeInterval) -> Date { pairingStart.addingTimeInterval(seconds) }

private func decodeReveal(_ payload: Data) -> (side: (key: Data, nonce: Data), session: Data)? {
    guard case let .reveal(_, session, key, nonce)? = try? PairingPacket(decoding: payload) else { return nil }
    return ((key, nonce), session)
}

/// A real joiner brought to the point where it shows a code for a scripted inviter.
private func joinerFacing(_ eve: ScriptedPeer, isInGroup: Bool = false) -> (joiner: PairingSession, session: Data) {
    let joiner = makeJoiner(seed: 700, isInGroup: isInGroup)
    var out = joiner.start(now: at(0))
    _ = joiner.receive(eve.helloPayload, from: link, now: at(0))
    out += joiner.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.1))
    out += joiner.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.7))
    let helloPayload = out.first { pairingKind($0.payload) == PairingKindByte.hello }!.payload
    guard case let .hello(_, joinerCommitment, _) = try! PairingPacket(decoding: helloPayload) else { fatalError() }
    let reveal = out.first { pairingKind($0.payload) == PairingKindByte.reveal }!.payload
    let revealed = decodeReveal(reveal)!
    eve.learn(other: PairingSide(publicKey: revealed.side.key, nonce: revealed.side.nonce, name: Data("Ana".utf8)))
    _ = joiner.receive(
        eve.revealPayload(otherCommitment: joinerCommitment), from: link, now: at(0.8)
    )
    return (joiner, revealed.session)
}

@Suite struct PairingManInTheMiddleTests {
    @Test func aMiddleManWithItsOwnKeysMakesTheTwoPhonesShowDifferentCodes() {
        // I (inviter) talks to M1 (the attacker's joiner side); J (joiner) talks to M2 (the attacker's
        // inviter side). The attacker has to pick its keys before it knows the real ones.
        var equal = 0
        let trials = 300
        for trial in 0..<trials {
            let seed = UInt64(1_000 + trial * 4)
            let left = PairingLab(inviter: makeInviter(seed: seed), joiner: makeJoiner(seed: seed + 1, name: "Ana"))
            let right = PairingLab(inviter: makeInviter(seed: seed + 2, name: "Ana"), joiner: makeJoiner(seed: seed + 3, name: "Ana"))
            left.start()
            left.bothNear()
            right.start()
            right.bothNear()
            guard let codeI = left.inviter.phase.shownCode, let codeM1 = left.joiner.phase.shownCode,
                  let codeM2 = right.inviter.phase.shownCode, let codeJ = right.joiner.phase.shownCode
            else {
                Issue.record("every pair should reach a code")
                return
            }
            #expect(codeI == codeM1, "each leg agrees with itself")
            #expect(codeM2 == codeJ)
            if codeI == codeJ { equal += 1 }
        }
        // Each trial is a 1 in 10 000 chance; 300 deterministic trials do not hit it.
        #expect(equal == 0)
    }

    @Test func aRevealThatIsNotWhatTheHelloCommittedToIsIgnored() throws {
        // The attacker saw the victim's reveal and now wants other keys, to make the codes agree:
        // the victim holds the commitment and refuses.
        let inviter = makeInviter(seed: 1)
        let eve = ScriptedPeer(role: .joiner, seed: 77)
        let beacon = inviter.start(now: at(0))
        _ = inviter.receive(eve.helloPayload, from: link, now: at(0))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.7))
        #expect(out.contains { pairingKind($0.payload) == PairingKindByte.reveal })

        guard case let .hello(_, ownCommitment, _) = try PairingPacket(decoding: beacon[0].payload) else {
            Issue.record("expected a hello")
            return
        }
        let otherKey = Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation
        let otherNonce = Data(repeating: 9, count: 16)
        // Different key, different nonce, each alone and together.
        for (key, nonce) in [(otherKey, nil), (nil, otherNonce), (otherKey, otherNonce)] as [(Data?, Data?)] {
            let forged = eve.revealPayload(otherCommitment: ownCommitment, publicKey: key, nonce: nonce)
            _ = inviter.receive(forged, from: link, now: at(1.2))
            #expect(inviter.phase.isFoundCandidate, "no code from a reveal that breaks the commitment")
        }
        // The honest reveal is still accepted afterwards.
        _ = inviter.receive(eve.revealPayload(otherCommitment: ownCommitment), from: link, now: at(1.5))
        #expect(inviter.phase.shownCode != nil)
    }

    @Test func aKeyOfLowOrderGivesNoCode() {
        let zero = Data(count: 32)
        let eve = ScriptedPeer(role: .joiner, seed: 78, publicKey: zero)
        let inviter = makeInviter(seed: 2)
        let beacon = inviter.start(now: at(0))
        _ = inviter.receive(eve.helloPayload, from: link, now: at(0))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.1))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.7))
        guard case let .hello(_, ownCommitment, _) = try! PairingPacket(decoding: beacon[0].payload) else {
            Issue.record("expected a hello")
            return
        }
        _ = inviter.receive(eve.revealPayload(otherCommitment: ownCommitment), from: link, now: at(1.1))
        #expect(inviter.phase.shownCode == nil)
        #expect(inviter.phase.isFoundCandidate)
    }

    @Test func aReflectedPacketIsNotAnotherPhone() {
        // An attacker plays the inviter's own packets back at it.
        let lab = PairingLab(seed: 3)
        lab.start()
        lab.bothNear()
        for packet in lab.sent where packet.from == .inviter {
            #expect(lab.inviter.receive(packet.payload, from: lab.inviterSeesJoiner, now: lab.now).isEmpty)
        }
        #expect(lab.inviter.phase.shownCode == lab.joiner.phase.shownCode)
    }
}

@Suite struct PairingTamperTests {
    private static let baselineKinds: [UInt8] = [1, 1, 2, 2, 3, 3, 4, 6]

    private func run(seed: UInt64 = 1, tamper: ((Int, PairingLab.Side, Data) -> [Data])?) -> PairingLab {
        let lab = PairingLab(seed: seed)
        lab.tamper = tamper
        lab.runToTheEnd()
        lab.letItTimeOut()
        return lab
    }

    private func baseline(seed: UInt64) -> [(from: PairingLab.Side, payload: Data)] {
        let lab = PairingLab(seed: seed)
        lab.runToTheEnd()
        return lab.sent
    }

    private func expectNoInvite(_ lab: PairingLab, index: Int, _ what: String) {
        let joinerDone = lab.joiner.phase == .done
        let inviterDone = lab.inviter.phase == .done
        if index < 7 {
            #expect(!joinerDone && !inviterDone, "\(what) of message \(index) must not finish the pairing")
            #expect(lab.joiner.takeOutcome() == nil)
            #expect(lab.inviter.takeOutcome() == nil)
            #expect(lab.joiner.phase.isFailed && lab.inviter.phase.isFailed)
        } else {
            // The ack is the last packet: by then the joiner has the invite, with both people's confirmation.
            #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
            #expect(!inviterDone, "\(what) of the ack: the inviter cannot know the key arrived")
            #expect(lab.inviter.takeOutcome() == nil)
            #expect(lab.inviter.phase == .failed(.timedOut))
        }
    }

    @Test func theBaselineHasTheExpectedMessages() {
        let sent = baseline(seed: 1)
        #expect(sent.map { pairingKind($0.payload)! } == Self.baselineKinds)
    }

    @Test func droppingAnySingleMessageEndsInFailure() {
        for index in 0..<Self.baselineKinds.count {
            let lab = run { current, _, payload in current == index ? [] : [payload] }
            expectNoInvite(lab, index: index, "dropping")
        }
    }

    @Test func alteringAnySingleBitOfAnyMessageEndsInFailure() {
        let reference = baseline(seed: 1)
        for (index, message) in reference.enumerated() {
            for position in 0..<message.payload.count {
                for bit: UInt8 in [0x01, 0x80] {
                    let lab = run { current, _, payload in
                        guard current == index else { return [payload] }
                        var altered = payload
                        altered[position] ^= bit
                        return [altered]
                    }
                    expectNoInvite(lab, index: index, "altering byte \(position)")
                }
            }
        }
    }

    @Test func aMessageOfAnEarlierSessionInPlaceOfTheRealOneEndsInFailure() {
        let old = baseline(seed: 999)
        for index in 0..<Self.baselineKinds.count {
            let lab = run { current, _, payload in current == index ? [old[index].payload] : [payload] }
            expectNoInvite(lab, index: index, "replacing by an old session's message")
        }
    }

    @Test func aWholeEarlierSessionReplayedIntoANewOneChangesNothing() {
        let old = baseline(seed: 999)
        let lab = PairingLab(seed: 1)
        lab.start()
        lab.bothNear()
        // The attacker pours the old exchange, in order, into both phones, at every stage.
        func replay() {
            for message in old {
                _ = lab.joiner.receive(message.payload, from: lab.joinerSeesInviter, now: lab.now)
                _ = lab.inviter.receive(message.payload, from: lab.inviterSeesJoiner, now: lab.now)
            }
        }
        replay()
        #expect(lab.inviter.phase.shownCode == lab.joiner.phase.shownCode)
        lab.tap(.inviter)
        replay()
        #expect(lab.joiner.phase.shownCode != nil)
        lab.tap(.joiner)
        replay()
        #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
    }

    @Test func aWholeEarlierSessionReplayedAloneFinishesNothing() {
        let old = baseline(seed: 999)
        let lab = PairingLab(seed: 1)
        lab.start()
        lab.bothNear()
        for message in old {
            _ = lab.joiner.receive(message.payload, from: lab.joinerSeesInviter, now: lab.now)
            _ = lab.inviter.receive(message.payload, from: lab.inviterSeesJoiner, now: lab.now)
        }
        lab.tap(.inviter)
        lab.tap(.joiner)
        // The real exchange completes normally; the old one contributed nothing to it.
        #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
        #expect(lab.sent.filter { pairingKind($0.payload) == PairingKindByte.invite }.count == 1)
    }

    @Test func swappingNeighbouringMessagesNeverGivesAWrongOrEarlyResult() {
        var succeeded: [Int] = []
        for index in 0..<(Self.baselineKinds.count - 1) {
            var held: Data?
            let lab = run { current, _, payload in
                if current == index {
                    held = payload
                    return []
                }
                if current == index + 1, let earlier = held { return [payload, earlier] }
                return [payload]
            }
            if lab.joiner.phase == .done {
                succeeded.append(index)
                #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
            } else {
                #expect(lab.joiner.takeOutcome() == nil)
            }
            #expect(!(lab.inviter.phase == .done && lab.joiner.phase != .done))
        }
        // Only reorders that keep every "needs the earlier message" dependency can succeed: the two
        // hellos (0, 1) and the two reveals (2, 3).
        #expect(Set(succeeded).isSubset(of: [0, 2]))
    }

    @Test func aDuplicatedMessageDoesNoHarm() {
        for index in 0..<Self.baselineKinds.count {
            var copies = 0
            let lab = PairingLab(seed: 1)
            lab.tamper = { current, _, payload in
                guard current == index else { return [payload] }
                copies += 1
                return [payload, payload, payload]
            }
            lab.runToTheEnd()
            #expect(lab.joiner.takeOutcome() == .join(pairingInvite()), "message \(index) delivered three times")
            #expect(lab.inviter.takeOutcome() == .invited(joinerName: "Ana"))
        }
    }

    @Test func forgedPacketsInjectedBesideTheRealOnesDoNotStopThePairing() {
        // For every packet, the attacker also delivers bit-flipped copies before it. The pairing still
        // completes, with the exact invite: a nearby phone cannot end it by injecting.
        let reference = baseline(seed: 1)
        _ = reference
        let lab = PairingLab(seed: 1)
        lab.tamper = { _, _, payload in
            var out: [Data] = []
            for position in stride(from: 0, to: payload.count, by: 5) {
                var altered = payload
                altered[position] ^= 0x04
                out.append(altered)
            }
            out.append(payload)
            return out
        }
        lab.runToTheEnd()
        #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
        #expect(lab.inviter.takeOutcome() == .invited(joinerName: "Ana"))
    }

    @Test func theGroupKeyIsNotOnTheWayInTheClear() {
        let lab = PairingLab(seed: 1)
        lab.runToTheEnd()
        let key = CryptoFixtures.groupKey.rawValue
        for message in lab.sent {
            #expect(message.payload.range(of: key) == nil)
            #expect(message.payload.range(of: Data("ffk1:".utf8)) == nil)
        }
        // And the invite packet is not the invite text under a different name.
        let invite = lab.sent.first { pairingKind($0.payload) == PairingKindByte.invite }!.payload
        #expect(invite.range(of: Data(pairingInvite().qrPayload.utf8.prefix(12))) == nil)
    }
}

@Suite struct PairingConfirmationTests {
    private func scriptedInviterRun(_ body: (PairingSession, ScriptedPeer, Data) -> Void) {
        let eve = ScriptedPeer(role: .inviter, seed: 55)
        let (joiner, session) = joinerFacing(eve)
        #expect(joiner.phase.shownCode == eve.code, "the real joiner agrees with the independent derivation")
        body(joiner, eve, session)
    }

    @Test func aScriptedInviterAndARealJoinerAgree() {
        scriptedInviterRun { joiner, eve, session in
            let tapOut = joiner.userConfirmedCode(now: at(1))
            #expect(tapOut.map { pairingKind($0.payload) } == [PairingKindByte.confirm])
            _ = joiner.receive(eve.confirmPayload(session: session), from: link, now: at(1.1))
            let invite = pairingInvite(name: "Eve")
            let out = joiner.receive(eve.invitePayload(text: invite.qrPayload, session: session), from: link, now: at(1.2))
            #expect(joiner.phase == .done)
            #expect(out.map { pairingKind($0.payload) } == [PairingKindByte.ack])
            #expect(joiner.takeOutcome() == .join(invite))
            // The ack the joiner sent is the one the independent derivation expects.
            #expect(out.first?.payload == eve.ackPayload(session: session))
        }
    }

    @Test func anInviteBeforeThePersonConfirmedIsIgnored() {
        scriptedInviterRun { joiner, eve, session in
            _ = joiner.receive(eve.confirmPayload(session: session), from: link, now: at(1))
            let out = joiner.receive(eve.invitePayload(text: pairingInvite().qrPayload, session: session), from: link, now: at(1.1))
            #expect(out.isEmpty)
            #expect(joiner.phase.shownCode != nil)
            #expect(joiner.takeOutcome() == nil)
            // Once the person confirms, the invite still has to come again; it is not remembered.
            _ = joiner.userConfirmedCode(now: at(2))
            #expect(joiner.phase == .waitingForOther)
            #expect(joiner.takeOutcome() == nil)
            _ = joiner.receive(eve.invitePayload(text: pairingInvite().qrPayload, session: session), from: link, now: at(2.1))
            #expect(joiner.phase == .done)
        }
    }

    @Test func anInviteWithoutTheInvitersConfirmIsIgnored() {
        scriptedInviterRun { joiner, eve, session in
            _ = joiner.userConfirmedCode(now: at(1))
            _ = joiner.receive(eve.invitePayload(text: pairingInvite().qrPayload, session: session), from: link, now: at(1.1))
            #expect(joiner.phase == .waitingForOther)
            #expect(joiner.takeOutcome() == nil)
        }
    }

    @Test func aConfirmWithAWrongMacIsIgnored() {
        scriptedInviterRun { joiner, eve, session in
            _ = joiner.userConfirmedCode(now: at(1))
            var forged = eve.confirmPayload(session: session)
            forged[forged.count - 1] ^= 1
            _ = joiner.receive(forged, from: link, now: at(1.1))
            _ = joiner.receive(eve.invitePayload(text: pairingInvite().qrPayload, session: session), from: link, now: at(1.2))
            #expect(joiner.phase == .waitingForOther)
            // The confirm of the other ROLE (a reflection of the joiner's own) is no good either.
            let reflected = PairingCrypto.mac(key: eve.keys!.confirm, purpose: .confirm, role: .joiner, transcript: eve.transcript!)
            let asInviter = try! PairingPacket.confirm(role: .inviter, session: session, mac: reflected).encoded()
            _ = joiner.receive(asInviter, from: link, now: at(1.3))
            _ = joiner.receive(eve.invitePayload(text: pairingInvite().qrPayload, session: session), from: link, now: at(1.4))
            #expect(joiner.phase == .waitingForOther)
        }
    }

    @Test func anInviteSealedUnderAnotherKeyIsIgnored() {
        scriptedInviterRun { joiner, eve, session in
            _ = joiner.userConfirmedCode(now: at(1))
            _ = joiner.receive(eve.confirmPayload(session: session), from: link, now: at(1.1))
            // Sealed under the confirm key instead of the invite key.
            let wrong = eve.invitePayload(text: pairingInvite().qrPayload, session: session, key: eve.keys!.confirm)
            _ = joiner.receive(wrong, from: link, now: at(1.2))
            #expect(joiner.phase == .waitingForOther)
            #expect(joiner.takeOutcome() == nil)
        }
    }

    @Test func anInviteThatIsNotAnInviteEndsAsAProtocolError() {
        scriptedInviterRun { joiner, eve, session in
            _ = joiner.userConfirmedCode(now: at(1))
            _ = joiner.receive(eve.confirmPayload(session: session), from: link, now: at(1.1))
            let out = joiner.receive(eve.invitePayload(text: "hello, not an invite", session: session), from: link, now: at(1.2))
            #expect(joiner.phase == .failed(.protocolError))
            #expect(joiner.takeOutcome() == nil)
            #expect(out.map { pairingKind($0.payload) } == [PairingKindByte.cancel])
        }
    }

    @Test func aForgedCancelCannotEndAPairingThatHasKeys() {
        scriptedInviterRun { joiner, eve, session in
            let forged = try! PairingPacket.cancel(role: .inviter, session: session, reason: .cancelled, mac: Data(count: 32)).encoded()
            _ = joiner.receive(forged, from: link, now: at(1))
            #expect(joiner.phase.shownCode != nil)
            // The real one, with the MAC, does.
            let mac = PairingCrypto.mac(
                key: eve.keys!.confirm, purpose: .cancel, role: .inviter, extra: Data([PairingCancelReason.codeMismatch.rawValue]),
                transcript: eve.transcript!)
            let real = try! PairingPacket.cancel(role: .inviter, session: session, reason: .codeMismatch, mac: mac).encoded()
            _ = joiner.receive(real, from: link, now: at(1.1))
            #expect(joiner.phase == .failed(.peerSawDifferentCode))
        }
    }

    @Test func aForgedCancelBeforeTheKeysOnlyMakesThePhoneStartOverWithAFreshKey() {
        let eve = ScriptedPeer(role: .joiner, seed: 56)
        let inviter = makeInviter(seed: 5)
        let first = inviter.start(now: at(0))
        _ = inviter.receive(eve.helloPayload, from: link, now: at(0))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(0.7))
        let session = decodeReveal(out.first { pairingKind($0.payload) == PairingKindByte.reveal }!.payload)!.session
        #expect(inviter.phase.isFoundCandidate)

        let forged = try! PairingPacket.cancel(role: .joiner, session: session, reason: .cancelled, mac: Data(count: 32)).encoded()
        let restart = inviter.receive(forged, from: link, now: at(0.8))
        #expect(inviter.phase == .searching, "not a failure: anybody can send this")
        let hello = restart.first { pairingKind($0.payload) == PairingKindByte.hello }
        #expect(hello != nil)
        #expect(hello?.payload != first.first?.payload, "the old key and nonce are never used again")
        // The sender is ignored for a while, then a new attempt is possible.
        _ = inviter.receive(eve.helloPayload, from: link, now: at(2))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(2))
        let ignored = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(2.6))
        #expect(ignored.isEmpty)
    }

    @Test func nothingIsSentWithoutBothConfirmations() {
        for first in [PairingLab.Side.inviter, .joiner] {
            let lab = PairingLab(seed: 6)
            lab.start()
            lab.bothNear()
            lab.tap(first)
            for step in 1...20 {
                lab.advance(1)
                lab.near(first)
                lab.tickBoth()
                _ = step
            }
            // 20 s of resends with one person confirmed: still no invite on the wire.
            #expect(!lab.sent.contains { pairingKind($0.payload) == PairingKindByte.invite })
            #expect(lab.joiner.takeOutcome() == nil)
        }
    }

    @Test func aRejectedCodeNeverSendsAnInvite() {
        let lab = PairingLab(seed: 7)
        lab.start()
        lab.bothNear()
        lab.tap(.joiner)
        lab.enqueue(lab.inviter.userRejectedCode(now: lab.now), from: .inviter)
        lab.drain()
        lab.tap(.inviter)
        for _ in 0..<10 {
            lab.advance(1)
            lab.tickBoth()
        }
        #expect(!lab.sent.contains { pairingKind($0.payload) == PairingKindByte.invite })
        #expect(lab.inviter.phase == .failed(.codeRejected))
        #expect(lab.joiner.phase == .failed(.peerSawDifferentCode))
    }
}

@Suite struct PairingSecretsTests {
    @Test func secretBytesAreOverwrittenOnWipe() {
        let secret = SecretBytes(Data([1, 2, 3, 4]))
        #expect(secret.data == Data([1, 2, 3, 4]))
        var pointer: UnsafeRawPointer?
        secret.withBytes { pointer = $0.baseAddress }
        secret.wipe()
        #expect(secret.isWiped)
        #expect(secret.data.isEmpty)
        secret.wipe()
        _ = pointer
    }

    @Test func aFinishedSessionHoldsNoKeys() {
        let lab = PairingLab(seed: 8)
        lab.runToTheEnd()
        #expect(lab.inviter.secretsAreWiped)
        // The joiner keeps the received invite until it is taken, and no longer.
        #expect(lab.joiner.secretsAreWiped)
        _ = lab.joiner.takeOutcome()
        #expect(lab.joiner.takeOutcome() == nil)
    }

    @Test func descriptionsDoNotShowTheInvite() {
        let outcome = PairingOutcome.join(pairingInvite())
        #expect(!String(describing: outcome).contains(Data(CryptoFixtures.groupKey.rawValue).hex))
        #expect(!String(reflecting: outcome).contains("ffk1:"))
        #expect(!String(describing: outcome).contains("ffk1:"))
    }
}
