import Foundation
import Testing
@testable import FriendFinderKit

private func at(_ seconds: TimeInterval) -> Date { pairingStart.addingTimeInterval(seconds) }

/// Findings of the independent review of the pairing core, one test each.
@Suite struct PairingReviewFixesTests {
    // MARK: Liveness: one phone sees the other as near later than the other way round

    /// Both phones are ticked and fed a reading every quarter of a second. The inviter sees the
    /// joiner near from the start; the joiner sees the inviter far (0.5 m) until `lag` seconds
    /// have passed. Returns the time when both showed the same code, or `nil`.
    private func timeToACode(lag: TimeInterval, seed: UInt64) -> TimeInterval? {
        let lab = PairingLab(seed: seed)
        lab.start()
        var elapsed = 0.0
        while elapsed < 59 {
            lab.enqueue(lab.inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: lab.inviterSeesJoiner, now: lab.now), from: .inviter)
            let joinerReading = elapsed >= lag ? 0.1 : 0.5
            lab.enqueue(lab.joiner.updateProximity(.uwb(distanceMeters: joinerReading), peer: lab.joinerSeesInviter, now: lab.now), from: .joiner)
            lab.drain()
            lab.tickBoth()
            if let a = lab.inviter.phase.shownCode, let b = lab.joiner.phase.shownCode, a == b { return elapsed }
            lab.advance(0.25)
            elapsed += 0.25
        }
        return nil
    }

    @Test(arguments: [0.0, 2, 5, 7, 9, 15])
    func twoPhonesReachACodeWhateverTheLagBetweenTheirReadings(lag: Double) {
        let time = timeToACode(lag: lag, seed: 21 + UInt64(lag))
        #expect(time != nil, "lag \(lag) s must not stall until the timeout")
        if let time { #expect(time <= lag + 20) }
    }

    @Test func aLockedPhoneKeepsBeaconingItsHelloUntilTheKeysExist() {
        let lab = PairingLab(seed: 31)
        lab.start()
        lab.near(.inviter)
        #expect(lab.inviter.phase.isFoundCandidate)
        lab.advance(1)
        let out = lab.inviter.tick(now: lab.now)
        let kinds = out.map { pairingKind($0.payload) }
        #expect(kinds.contains(PairingKindByte.hello))
        #expect(kinds.contains(PairingKindByte.reveal))
    }

    // MARK: Security: the bound on silent guesses at the code

    /// A scripted joiner (with its own keys) that is heard by a real inviter, held near, and then
    /// withdraws after the inviter revealed its key: the attack that tries again with a new key
    /// until the code it computes in private matches the one it shows on the other leg.
    private struct Attempt {
        let eve: ScriptedPeer
        let link: PairingPeer
        let revealSession: Data
    }

    private func attempt(_ index: Int, on inviter: PairingSession, at start: TimeInterval) -> Attempt? {
        let eve = ScriptedPeer(role: .joiner, seed: UInt64(900 + index))
        let link = PairingPeer(rawValue: UInt64(0xE0 + index))
        _ = inviter.receive(eve.helloPayload, from: link, now: at(start))
        _ = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(start + 0.1))
        let out = inviter.updateProximity(.uwb(distanceMeters: 0.1), peer: link, now: at(start + 0.7))
        guard let reveal = out.first(where: { pairingKind($0.payload) == PairingKindByte.reveal }),
              case let .reveal(_, session, _, _)? = try? PairingPacket(decoding: reveal.payload)
        else { return nil }
        return Attempt(eve: eve, link: link, revealSession: session)
    }

    @Test func withdrawingAfterTheInvitersRevealWorksOnceAndThenEndsTheMode() {
        let inviter = makeInviter(seed: 41)
        _ = inviter.start(now: at(0))
        var shownACode = false
        // First attempt: the cancel before the keys exist makes the inviter start over, once.
        guard let first = attempt(0, on: inviter, at: 1) else { Issue.record("no reveal"); return }
        let cancel = try! PairingPacket.cancel(role: .joiner, session: first.revealSession, reason: .cancelled, mac: Data(count: 32)).encoded()
        _ = inviter.receive(cancel, from: first.link, now: at(1.8))
        shownACode = shownACode || inviter.phase.shownCode != nil
        #expect(inviter.phase == .searching)
        // Second attempt, a fresh key and a new link: the same trick now ends the mode in view.
        guard let second = attempt(1, on: inviter, at: 3) else { Issue.record("no reveal"); return }
        let cancel2 = try! PairingPacket.cancel(role: .joiner, session: second.revealSession, reason: .cancelled, mac: Data(count: 32)).encoded()
        _ = inviter.receive(cancel2, from: second.link, now: at(3.8))
        shownACode = shownACode || inviter.phase.shownCode != nil
        #expect(inviter.phase == .failed(.interrupted))
        #expect(!shownACode, "the person never saw a code, only the end")
        #expect(inviter.secretsAreWiped)
        #expect(inviter.takeOutcome() == nil)
    }

    @Test func staySilentAfterTheRevealIsTheSameAsWithdrawing() {
        // Waiting out `revealWait` instead of sending a cancel counts the same way.
        let inviter = makeInviter(seed: 42)
        _ = inviter.start(now: at(0))
        #expect(attempt(0, on: inviter, at: 1) != nil)
        _ = inviter.tick(now: at(8))
        #expect(inviter.phase == .searching)
        #expect(attempt(1, on: inviter, at: 9) != nil)
        _ = inviter.tick(now: at(16))
        #expect(inviter.phase == .failed(.interrupted))
    }

    @Test func aRestartCanBeSpentJustOncePerMode() {
        let config = PairingConfig()
        #expect(config.maxRestarts == 1)
        var generous = PairingConfig()
        generous.maxRestarts = 3
        let inviter = makeInviter(seed: 43, config: generous)
        _ = inviter.start(now: at(0))
        var time = 1.0
        for index in 0..<3 {
            #expect(attempt(index, on: inviter, at: time) != nil)
            _ = inviter.tick(now: at(time + 7))
            #expect(inviter.phase == .searching)
            time += 8
        }
        #expect(attempt(3, on: inviter, at: time) != nil)
        _ = inviter.tick(now: at(time + 7))
        #expect(inviter.phase == .failed(.interrupted))
    }

    // MARK: Canonical names

    @Test func aHelloWhoseNameStartsWithAByteOrderMarkIsRefused() throws {
        let plain = try PairingPacket.hello(role: .joiner, commitment: Data(repeating: 1, count: 32), name: "A").encoded()
        // version, kind, role, commitment (32), length, name
        let nameOffset = 3 + 32 + 1
        var withBOM = Data(plain.prefix(nameOffset - 1))
        withBOM.append(4)
        withBOM.append(contentsOf: [0xEF, 0xBB, 0xBF, 0x41])
        #expect(throws: (any Error).self) { _ = try PairingPacket(decoding: withBOM) }
        // The plain one still decodes, and re-encodes to the same bytes.
        let decoded = try PairingPacket(decoding: plain)
        #expect(try decoded.encoded() == plain)
    }
}
