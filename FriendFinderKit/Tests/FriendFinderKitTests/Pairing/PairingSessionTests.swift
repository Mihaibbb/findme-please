import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

private func at(_ seconds: TimeInterval) -> Date { pairingStart.addingTimeInterval(seconds) }

private let inviterLink = PairingPeer(rawValue: 0xA1)

/// A joiner that has started and heard one inviter's hello on `inviterLink` at t = 0.
private func joinerHearingAnInviter(config: PairingConfig = .standard) -> (joiner: PairingSession, inviter: PairingSession) {
    let inviter = makeInviter(seed: 11)
    let joiner = makeJoiner(seed: 12, config: config)
    _ = joiner.start(now: at(0))
    for packet in inviter.start(now: at(0)) {
        _ = joiner.receive(packet.payload, from: inviterLink, now: at(0))
    }
    return (joiner, inviter)
}

private func isReveal(_ outgoing: PairingOutgoing) -> Bool { pairingKind(outgoing.payload) == PairingKindByte.reveal }

@Suite struct PairingEndToEndTests {
    @Test func twoPhonesGetTheSameCodeAndTheJoinerGetsTheExactInvite() {
        let lab = PairingLab(seed: 1)
        #expect(lab.inviter.phase == .idle)
        lab.start()
        #expect(lab.inviter.phase == .searching)
        #expect(lab.joiner.phase == .searching)

        lab.bothNear()
        guard let inviterCode = lab.inviter.phase.shownCode, let joinerCode = lab.joiner.phase.shownCode else {
            Issue.record("both phones should show a code")
            return
        }
        #expect(inviterCode == joinerCode)
        #expect(inviterCode.count == 4)
        #expect(inviterCode.allSatisfy(\.isASCII) && inviterCode.allSatisfy(\.isNumber))
        #expect(lab.inviter.phase == .showingCode(code: inviterCode, name: "Ana"))
        #expect(lab.joiner.phase == .showingCode(code: joinerCode, name: "Mihai"))

        // Nothing but hellos, reveals so far: no confirm, no invite.
        #expect(lab.sent.allSatisfy { [PairingKindByte.hello, PairingKindByte.reveal].contains(pairingKind($0.payload)!) })

        lab.tap(.inviter)
        #expect(lab.inviter.phase == .waitingForOther)
        #expect(lab.joiner.takeOutcome() == nil)
        #expect(!lab.sent.contains { pairingKind($0.payload) == PairingKindByte.invite }, "no invite before both confirmed")

        lab.tap(.joiner)
        #expect(lab.joiner.phase == .done)
        #expect(lab.inviter.phase == .done)
        let sentKinds = lab.sent.map { pairingKind($0.payload)! }
        #expect(sentKinds == [1, 1, 2, 2, 3, 3, 4, 6])

        let outcome = lab.joiner.takeOutcome()
        #expect(outcome == .join(pairingInvite()))
        if case let .join(invite)? = outcome {
            #expect(invite.qrPayload == pairingInvite().qrPayload)
        }
        #expect(lab.inviter.takeOutcome() == .invited(joinerName: "Ana"))
        #expect(lab.joiner.takeOutcome() == nil)
        #expect(lab.inviter.takeOutcome() == nil)
        #expect(lab.inviter.secretsAreWiped)
        #expect(lab.joiner.secretsAreWiped)
    }

    @Test func aJoinerAlreadyInAGroupGetsAReplaceOutcome() {
        let lab = PairingLab(seed: 2, joinerInGroup: true)
        lab.runToTheEnd()
        #expect(lab.joiner.takeOutcome() == .replaceGroup(pairingInvite()))
    }

    @Test func theCodeDoesNotDependOnWhoTapsFirst() {
        let lab = PairingLab(seed: 3)
        lab.start()
        lab.bothNear()
        lab.tap(.joiner)
        #expect(lab.joiner.phase == .waitingForOther)
        #expect(lab.inviter.phase.shownCode != nil)
        lab.tap(.inviter)
        #expect(lab.inviter.phase == .done)
        #expect(lab.joiner.phase == .done)
        #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
    }

    @Test func theNearPhoneFindsTheOtherEvenWhenItIsFirstToStartAndLast() {
        // The joiner is near the inviter long before the inviter feels the joiner near.
        let lab = PairingLab(seed: 4)
        lab.start()
        lab.near(.joiner)
        #expect(lab.joiner.phase == .foundCandidate(name: "Mihai"))
        lab.advance(2)
        lab.near(.inviter)
        #expect(lab.inviter.phase.shownCode != nil)
        #expect(lab.inviter.phase.shownCode == lab.joiner.phase.shownCode)
    }

    @Test func everyPairingUsesFreshKeysAndNonces() {
        var codes = Set<String>()
        var commitments = Set<Data>()
        for seed in 1...40 {
            let lab = PairingLab(seed: UInt64(seed))
            lab.start()
            lab.bothNear()
            codes.insert(lab.inviter.phase.shownCode ?? "")
            commitments.insert(lab.sent[0].payload)
            commitments.insert(lab.sent[1].payload)
        }
        #expect(commitments.count == 80)
        #expect(codes.count > 30, "different sessions give different codes")

        // With the system random generator and keys, two sessions never repeat a hello.
        let first = PairingSession(mode: .joiner(isInGroup: false), displayName: "Ana")
        let second = PairingSession(mode: .joiner(isInGroup: false), displayName: "Ana")
        #expect(first.start(now: at(0)).first?.payload != second.start(now: at(0)).first?.payload)
    }

    @Test func theCodeIsComputedFromTheDocumentedTranscript() throws {
        // Recompute the code by hand from the packets that crossed the wire.
        let lab = PairingLab(seed: 5)
        lab.start()
        lab.bothNear()
        let revealFromInviter = try #require(lab.sent.first { $0.from == .inviter && pairingKind($0.payload) == 2 })
        let revealFromJoiner = try #require(lab.sent.first { $0.from == .joiner && pairingKind($0.payload) == 2 })
        guard case let .reveal(_, _, inviterKey, inviterNonce) = try PairingPacket(decoding: revealFromInviter.payload),
              case let .reveal(_, _, joinerKey, joinerNonce) = try PairingPacket(decoding: revealFromJoiner.payload)
        else { Issue.record("not reveals"); return }

        func side(_ key: Data, _ nonce: Data, _ name: String) -> Data {
            key + nonce + Data([UInt8(name.utf8.count)]) + Data(name.utf8)
        }
        var transcript = SHA256()
        transcript.update(data: Data("friendfinder/v1/pairing/transcript".utf8))
        transcript.update(data: Data([1]))
        transcript.update(data: side(inviterKey, inviterNonce, "Mihai"))
        transcript.update(data: side(joinerKey, joinerNonce, "Ana"))
        let transcriptHash = Data(transcript.finalize())

        var codeHash = SHA256()
        codeHash.update(data: Data("friendfinder/v1/pairing/code".utf8))
        codeHash.update(data: transcriptHash)
        let first4 = Array(Data(codeHash.finalize()).prefix(4))
        let number = first4.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 10_000
        #expect(lab.inviter.phase.shownCode == String(format: "%04d", number))
    }

    @Test func beaconsAreSentAgainEverySecondUntilSomeoneAnswers() {
        let session = makeInviter(seed: 20)
        let first = session.start(now: at(0))
        #expect(first.count == 1)
        #expect(first[0].destination == .allLinks)
        #expect(session.tick(now: at(0.5)).isEmpty)
        let second = session.tick(now: at(1))
        #expect(second.map(\.payload) == first.map(\.payload), "the same commitment is repeated")
        #expect(session.tick(now: at(1.2)).isEmpty)
        #expect(session.tick(now: at(2)).count == 1)
    }

    @Test func resendsFillInLostPackets() {
        // Lose every packet once, then let the resends through: the pairing still completes.
        let lab = PairingLab(seed: 6)
        var seen = Set<Data>()
        lab.tamper = { _, _, payload in
            if seen.insert(payload).inserted { return [] }
            return [payload]
        }
        lab.start()
        lab.near(.inviter)
        lab.near(.joiner)
        for _ in 0..<12 {
            lab.advance(1)
            lab.near(.inviter)
            lab.near(.joiner)
            if lab.inviter.phase.shownCode != nil, lab.joiner.phase.shownCode != nil { break }
            lab.tickBoth()
        }
        #expect(lab.inviter.phase.shownCode != nil)
        #expect(lab.inviter.phase.shownCode == lab.joiner.phase.shownCode)
        lab.tap(.inviter)
        lab.tap(.joiner)
        for _ in 0..<12 where !(lab.inviter.isFinished && lab.joiner.isFinished) {
            lab.advance(1)
            lab.tickBoth()
        }
        #expect(lab.joiner.takeOutcome() == .join(pairingInvite()))
        #expect(lab.inviter.takeOutcome() == .invited(joinerName: "Ana"))
    }

    @Test func theLastPacketIsRepeatedForAFewSecondsAfterTheResult() {
        let lab = PairingLab(seed: 7)
        lab.runToTheEnd()
        #expect(lab.joiner.phase == .done)
        lab.advance(1)
        let again = lab.joiner.tick(now: lab.now)
        #expect(again.count == 1)
        #expect(pairingKind(again[0].payload) == PairingKindByte.ack)
        lab.advance(10)
        #expect(lab.joiner.tick(now: lab.now).isEmpty)
        #expect(lab.inviter.tick(now: lab.now).isEmpty)
    }

    @Test func receivingAfterTheEndChangesNothing() {
        let lab = PairingLab(seed: 8)
        lab.runToTheEnd()
        let before = lab.sent.count
        for packet in lab.sent.prefix(before) {
            #expect(lab.joiner.receive(packet.payload, from: lab.joinerSeesInviter, now: lab.now).isEmpty)
            #expect(lab.inviter.receive(packet.payload, from: lab.inviterSeesJoiner, now: lab.now).isEmpty)
        }
        #expect(lab.joiner.phase == .done)
        #expect(lab.inviter.phase == .done)
    }
}

@Suite struct PairingProximityTests {
    @Test func nothingIsAnsweredWithoutAReading() {
        let (joiner, _) = joinerHearingAnInviter()
        var out: [PairingOutgoing] = []
        for second in 1...30 { out += joiner.tick(now: at(Double(second))) }
        #expect(!out.contains(where: isReveal))
        #expect(joiner.phase == .searching)
    }

    @Test func farAndUnknownReadingsAnswerNothing() {
        let (joiner, _) = joinerHearingAnInviter()
        var out: [PairingOutgoing] = []
        for second in 0..<20 {
            let proximity: PairingProximity = [.far, .unknown, .rssi(dBm: -60), .uwb(distanceMeters: 0.31)][second % 4]
            out += joiner.updateProximity(proximity, peer: inviterLink, now: at(Double(second)))
            out += joiner.tick(now: at(Double(second) + 0.5))
        }
        #expect(!out.contains(where: isReveal))
        #expect(joiner.phase == .searching)
    }

    @Test func aUwbDistanceOfThirtyCentimetresIsNear() {
        let (joiner, _) = joinerHearingAnInviter()
        _ = joiner.updateProximity(.uwb(distanceMeters: 0.3), peer: inviterLink, now: at(1))
        #expect(joiner.phase == .searching, "settling first")
        let out = joiner.updateProximity(.uwb(distanceMeters: 0.3), peer: inviterLink, now: at(1.5))
        #expect(out.contains(where: isReveal))
        #expect(joiner.phase == .foundCandidate(name: "Mihai"))
    }

    @Test func aUwbDistanceJustOverThirtyCentimetresIsNotNearEvenWithAStrongSignal() {
        let (joiner, _) = joinerHearingAnInviter()
        var out: [PairingOutgoing] = []
        for step in 0..<10 {
            let now = at(1 + Double(step) * 0.5)
            out += joiner.updateProximity(.rssi(dBm: -30), peer: inviterLink, now: now)
            out += joiner.updateProximity(.uwb(distanceMeters: 0.31), peer: inviterLink, now: now)
        }
        #expect(!out.contains(where: isReveal), "a fresh UWB distance overrides the signal strength")
    }

    @Test func aSignalOfMinus45IsNearOnlyAfterOneSecond() {
        let (joiner, _) = joinerHearingAnInviter()
        func reading(_ dBm: Int, _ time: TimeInterval) -> [PairingOutgoing] {
            joiner.updateProximity(.rssi(dBm: dBm), peer: inviterLink, now: at(time))
        }
        #expect(reading(-45, 1).isEmpty)
        #expect(reading(-45, 1.5).isEmpty)
        #expect(reading(-45, 2.0).isEmpty, "near from 2.0, but settling for half a second")
        #expect(joiner.phase == .searching)
        #expect(reading(-45, 2.5).contains(where: isReveal))
    }

    @Test func aWeakerReadingRestartsTheOneSecond() {
        let (joiner, _) = joinerHearingAnInviter()
        func reading(_ dBm: Int, _ time: TimeInterval) -> [PairingOutgoing] {
            joiner.updateProximity(.rssi(dBm: dBm), peer: inviterLink, now: at(time))
        }
        _ = reading(-40, 1)
        _ = reading(-46, 1.6)
        _ = reading(-40, 1.7)
        #expect(reading(-40, 2.5).isEmpty, "only 0.8 s since the dip")
        #expect(reading(-40, 2.7).isEmpty, "sustained, now settling")
        #expect(reading(-40, 3.3).contains(where: isReveal))
    }

    @Test func aGapBetweenReadingsRestartsTheOneSecond() {
        let (joiner, inviter) = joinerHearingAnInviter()
        func reading(_ time: TimeInterval) -> [PairingOutgoing] {
            joiner.updateProximity(.rssi(dBm: -40), peer: inviterLink, now: at(time))
        }
        let beacon = inviter.tick(now: at(1))
        func hear(at time: TimeInterval) {
            for packet in beacon { _ = joiner.receive(packet.payload, from: inviterLink, now: at(time)) }
        }
        _ = reading(1)
        // Nothing for 5 s (the inviter keeps beaconing), then one strong reading: not "sustained for 1 s".
        hear(at: 6)
        #expect(reading(6).isEmpty)
        #expect(reading(6.9).isEmpty)
        _ = reading(7.1)
        #expect(reading(7.7).contains(where: isReveal))
    }

    @Test func aStaleReadingCountsForNothing() {
        let (joiner, inviter) = joinerHearingAnInviter()
        _ = joiner.updateProximity(.rssi(dBm: -40), peer: inviterLink, now: at(1))
        _ = joiner.updateProximity(.rssi(dBm: -40), peer: inviterLink, now: at(1.4))
        // The inviter keeps beaconing but no reading comes: at 5.5 the last one is 4.1 s old.
        for packet in inviter.tick(now: at(1)) { _ = joiner.receive(packet.payload, from: inviterLink, now: at(5.4)) }
        let out = joiner.tick(now: at(5.5))
        #expect(!out.contains(where: isReveal))
        #expect(joiner.phase == .searching)
    }

    @Test func unavailableSignalValuesAreIgnored() {
        let (joiner, _) = joinerHearingAnInviter()
        var out: [PairingOutgoing] = []
        for step in 0..<10 {
            out += joiner.updateProximity(.rssi(dBm: 127), peer: inviterLink, now: at(1 + Double(step) * 0.5))
            out += joiner.updateProximity(.uwb(distanceMeters: .nan), peer: inviterLink, now: at(1 + Double(step) * 0.5))
            out += joiner.updateProximity(.uwb(distanceMeters: -1), peer: inviterLink, now: at(1 + Double(step) * 0.5))
        }
        #expect(!out.contains(where: isReveal))
    }

    @Test func aNearPhoneThatSentNoHelloIsNotACandidate() {
        let joiner = makeJoiner(seed: 30)
        _ = joiner.start(now: at(0))
        var out: [PairingOutgoing] = []
        for step in 0..<10 {
            out += joiner.updateProximity(.uwb(distanceMeters: 0.05), peer: inviterLink, now: at(Double(step) * 0.5))
        }
        #expect(out.isEmpty)
        #expect(joiner.phase == .searching)
    }

    @Test func aPhoneInTheSameModeIsNotACandidate() {
        let other = makeJoiner(seed: 31, name: "Dan")
        let joiner = makeJoiner(seed: 32)
        _ = joiner.start(now: at(0))
        for packet in other.start(now: at(0)) {
            _ = joiner.receive(packet.payload, from: inviterLink, now: at(0))
        }
        var out: [PairingOutgoing] = []
        for step in 0..<10 {
            out += joiner.updateProximity(.uwb(distanceMeters: 0.05), peer: inviterLink, now: at(Double(step) * 0.5))
        }
        #expect(!out.contains(where: isReveal))
        #expect(joiner.phase == .searching)
    }

    @Test func movingApartBeforeConfirmingEndsThePairingAndHidesTheCode() {
        let lab = PairingLab(seed: 40)
        lab.start()
        lab.bothNear()
        #expect(lab.inviter.phase.shownCode != nil)
        // The joiner side loses the signal: the code goes away at once, the pairing ends after the grace.
        lab.advance(0.2)
        lab.near(.joiner, .far)
        #expect(lab.joiner.phase == .foundCandidate(name: "Mihai"))
        lab.advance(1)
        lab.near(.joiner, .far)
        #expect(lab.joiner.phase == .foundCandidate(name: "Mihai"))
        lab.advance(3)
        lab.tick(.joiner)
        #expect(lab.joiner.phase == .failed(.movedAway))
        // The other side hears the cancel (authenticated, keys exist) and ends too.
        #expect(lab.inviter.phase == .failed(.peerCancelled))
        #expect(lab.joiner.takeOutcome() == nil)
    }

    @Test func comingBackWithinTheGraceKeepsThePairing() {
        let lab = PairingLab(seed: 41)
        lab.start()
        lab.bothNear()
        lab.advance(0.5)
        lab.near(.joiner, .far)
        #expect(lab.joiner.phase.shownCode == nil)
        lab.advance(1)
        lab.near(.joiner)
        #expect(lab.joiner.phase.shownCode != nil)
        lab.advance(5)
        lab.near(.joiner)
        #expect(lab.joiner.phase.shownCode != nil)
    }

    @Test func afterConfirmingTheTwoPhonesMayMoveApart() {
        let lab = PairingLab(seed: 42)
        lab.start()
        lab.bothNear()
        lab.tap(.inviter)
        lab.advance(1)
        lab.near(.inviter, .far)
        lab.advance(10)
        lab.near(.inviter, .far)
        #expect(lab.inviter.phase == .waitingForOther)
        lab.near(.joiner)
        lab.tap(.joiner)
        #expect(lab.joiner.phase == .done)
    }
}

@Suite struct PairingSeveralNearbyTests {
    private func inviterWithTwoJoiners() -> (inviter: PairingSession, a: PairingPeer, b: PairingPeer) {
        let inviter = makeInviter(seed: 50)
        let a = PairingPeer(rawValue: 0xA)
        let b = PairingPeer(rawValue: 0xB)
        _ = inviter.start(now: at(0))
        for (seed, peer) in [(UInt64(51), a), (UInt64(52), b)] {
            let joiner = makeJoiner(seed: seed, name: "J\(seed)")
            for packet in joiner.start(now: at(0)) {
                _ = inviter.receive(packet.payload, from: peer, now: at(0))
            }
        }
        return (inviter, a, b)
    }

    @Test func twoCandidatesNearAtOnceAreRefusedAndNothingIsRevealed() {
        let (inviter, a, b) = inviterWithTwoJoiners()
        var out: [PairingOutgoing] = []
        out += inviter.updateProximity(.rssi(dBm: -40), peer: a, now: at(1))
        out += inviter.updateProximity(.rssi(dBm: -42), peer: b, now: at(1.1))
        #expect(inviter.phase == .failed(.severalNearby))
        #expect(!out.contains(where: isReveal))
        #expect(inviter.takeOutcome() == nil)
        // And it stays refused.
        out += inviter.updateProximity(.rssi(dBm: -40), peer: a, now: at(3))
        out += inviter.tick(now: at(4))
        #expect(!out.contains(where: isReveal))
    }

    @Test func aSecondPhoneComingCloseDuringTheSettleWindowIsRefused() {
        let (inviter, a, b) = inviterWithTwoJoiners()
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.2), peer: b, now: at(1.3))
        #expect(inviter.phase == .failed(.severalNearby))
        #expect(!out.contains(where: isReveal))
    }

    @Test func oneNearAndOneFarIsFine() {
        let (inviter, a, b) = inviterWithTwoJoiners()
        _ = inviter.updateProximity(.rssi(dBm: -80), peer: b, now: at(1))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(1.6))
        #expect(out.contains(where: isReveal))
        #expect(out.allSatisfy { $0.destination == .peer(a) }, "only the near phone is answered")
        #expect(inviter.phase == .foundCandidate(name: "J51"))
    }

    @Test func aSecondPhoneComingCloseAfterTheLockIsIgnored() {
        let (inviter, a, b) = inviterWithTwoJoiners()
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(1))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(1.6))
        #expect(inviter.phase == .foundCandidate(name: "J51"))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: b, now: at(2))
        #expect(!out.contains(where: isReveal))
        #expect(inviter.phase == .foundCandidate(name: "J51"))
    }

    @Test func aPhoneThatWentQuietIsNoLongerACandidate() {
        let (inviter, a, b) = inviterWithTwoJoiners()
        // b's hello is 6 s old (the lifetime is 5 s) when a's reading arrives.
        _ = inviter.updateProximity(.rssi(dBm: -40), peer: b, now: at(0.5))
        _ = inviter.updateProximity(.far, peer: b, now: at(6))
        for packet in makeJoiner(seed: 51, name: "J51").start(now: at(6)) {
            _ = inviter.receive(packet.payload, from: a, now: at(6))
        }
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(6.1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: a, now: at(6.7))
        #expect(out.contains(where: isReveal))
    }
}

enum PairingStage: CaseIterable, Sendable { case searching, foundCandidate, showingCode, waitingForOther }

@Suite struct PairingCancelAndTimeoutTests {
    /// Brings a lab to a stage, as seen by `side`.
    private func lab(in stage: PairingStage, side: PairingLab.Side, seed: UInt64) -> PairingLab {
        let lab = PairingLab(seed: seed)
        lab.start()
        switch stage {
        case .searching:
            break
        case .foundCandidate:
            lab.near(side)
        case .showingCode:
            lab.bothNear()
        case .waitingForOther:
            lab.bothNear()
            lab.tap(side)
        }
        return lab
    }

    @Test(arguments: [PairingLab.Side.inviter, .joiner])
    func theStagesAreWhatTheTestsThinkTheyAre(side: PairingLab.Side) {
        #expect(lab(in: .searching, side: side, seed: 60).session(side).phase == .searching)
        #expect(lab(in: .foundCandidate, side: side, seed: 61).session(side).phase.isFoundCandidate)
        #expect(lab(in: .showingCode, side: side, seed: 62).session(side).phase.shownCode != nil)
        #expect(lab(in: .waitingForOther, side: side, seed: 63).session(side).phase == .waitingForOther)
    }

    @Test(arguments: PairingStage.allCases, [PairingLab.Side.inviter, .joiner])
    func cancelEndsTheMode(stage: PairingStage, side: PairingLab.Side) {
        let lab = lab(in: stage, side: side, seed: 70)
        let session = lab.session(side)
        let out = session.cancel(now: lab.now)
        #expect(session.phase == .failed(.cancelled))
        #expect(session.takeOutcome() == nil)
        #expect(session.secretsAreWiped)
        if stage == .searching {
            #expect(out.isEmpty, "nobody to tell")
        } else {
            #expect(out.count == 1)
            #expect(pairingKind(out[0].payload) == PairingKindByte.cancel)
        }
        // A second cancel, a tap and a tick do nothing.
        #expect(session.cancel(now: lab.now).isEmpty)
        #expect(session.userConfirmedCode(now: lab.now).isEmpty)
        #expect(session.phase == .failed(.cancelled))

        // The other phone hears it.
        lab.enqueue(out, from: side)
        lab.drain()
        let other = lab.session(side == .inviter ? .joiner : .inviter)
        switch stage {
        case .searching:
            #expect(other.phase == .searching)
        case .foundCandidate:
            // No keys yet: a cancel cannot be authenticated, so the other phone only starts over.
            #expect(!other.isFinished)
        case .showingCode, .waitingForOther:
            #expect(other.phase == .failed(.peerCancelled))
            #expect(other.takeOutcome() == nil)
        }
    }

    @Test(arguments: PairingStage.allCases, [PairingLab.Side.inviter, .joiner])
    func theModeTimesOutAfterSixtySecondsFromEveryStage(stage: PairingStage, side: PairingLab.Side) {
        let lab = lab(in: stage, side: side, seed: 71)
        let session = lab.session(side)
        let startedAt = pairingStart
        lab.now = startedAt.addingTimeInterval(59.9)
        #expect(!session.tick(now: lab.now).contains { pairingKind($0.payload) == PairingKindByte.cancel })
        #expect(!session.isFinished)
        lab.now = startedAt.addingTimeInterval(60)
        lab.tick(side)
        #expect(session.phase == .failed(.timedOut))
        #expect(session.takeOutcome() == nil)
        #expect(session.secretsAreWiped)
    }

    @Test func aTimeoutIsNoticedByTheNextCallOfAnyKind() {
        let late = pairingStart.addingTimeInterval(61)
        let receiving = makeJoiner(seed: 80)
        _ = receiving.start(now: pairingStart)
        _ = receiving.receive(Data([1, 2, 3]), from: inviterLink, now: late)
        #expect(receiving.phase == .failed(.timedOut))

        let proximity = makeJoiner(seed: 81)
        _ = proximity.start(now: pairingStart)
        _ = proximity.updateProximity(.far, peer: inviterLink, now: late)
        #expect(proximity.phase == .failed(.timedOut))

        let tapping = makeJoiner(seed: 82)
        _ = tapping.start(now: pairingStart)
        _ = tapping.userConfirmedCode(now: late)
        #expect(tapping.phase == .failed(.timedOut))
    }

    @Test func aRejectedCodeEndsBothSidesAndSaysWhy() {
        let lab = PairingLab(seed: 90)
        lab.start()
        lab.bothNear()
        lab.enqueue(lab.joiner.userRejectedCode(now: lab.now), from: .joiner)
        lab.drain()
        #expect(lab.joiner.phase == .failed(.codeRejected))
        #expect(lab.inviter.phase == .failed(.peerSawDifferentCode))
        #expect(lab.sent.last.map { pairingKind($0.payload) } == PairingKindByte.cancel)
        #expect(lab.joiner.takeOutcome() == nil)
        #expect(lab.inviter.takeOutcome() == nil)
        #expect(!lab.sent.contains { pairingKind($0.payload) == PairingKindByte.invite })
    }

    @Test func rejectingIsOnlyPossibleWhileACodeIsAvailable() {
        let session = makeJoiner(seed: 91)
        #expect(session.userRejectedCode(now: pairingStart).isEmpty)
        _ = session.start(now: pairingStart)
        #expect(session.userRejectedCode(now: pairingStart).isEmpty)
        #expect(session.phase == .searching)
    }

    @Test func tappingConfirmBeforeACodeDoesNothing() {
        let lab = PairingLab(seed: 92)
        lab.start()
        #expect(lab.inviter.userConfirmedCode(now: lab.now).isEmpty)
        lab.near(.inviter)
        #expect(lab.inviter.phase.isFoundCandidate)
        #expect(lab.inviter.userConfirmedCode(now: lab.now).isEmpty)
        #expect(lab.inviter.phase.isFoundCandidate)
    }

    @Test func aSessionThatWasNeverStartedDoesNothing() {
        let session = makeInviter(seed: 93)
        #expect(session.phase == .idle)
        #expect(session.tick(now: pairingStart).isEmpty)
        #expect(session.cancel(now: pairingStart).isEmpty)
        #expect(session.receive(Data([1, 1, 1]), from: inviterLink, now: pairingStart).isEmpty)
        #expect(session.updateProximity(.uwb(distanceMeters: 0.1), peer: inviterLink, now: pairingStart).isEmpty)
        #expect(session.phase == .idle)
    }

    @Test func aCandidateThatNeverRevealsIsDroppedAndTheSessionStartsOverWithAFreshKey() {
        let lab = PairingLab(seed: 95)
        lab.start()
        let firstHello = lab.sent[0].payload
        lab.near(.inviter)
        #expect(lab.inviter.phase.isFoundCandidate)
        // The joiner never answers (it never got a reading). After the reveal wait, the inviter starts over.
        for _ in 0..<7 {
            lab.advance(1)
            lab.tick(.inviter)
        }
        #expect(lab.inviter.phase == .searching)
        let secondHello = lab.sent.last { $0.from == .inviter && pairingKind($0.payload) == PairingKindByte.hello }!.payload
        #expect(secondHello != firstHello, "a new key and nonce, so a new commitment")
    }
}

extension PairingPhase {
    var isFoundCandidate: Bool {
        if case .foundCandidate = self { return true }
        return false
    }
}
