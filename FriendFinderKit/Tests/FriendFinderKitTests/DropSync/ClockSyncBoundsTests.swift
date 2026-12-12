import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

/// The clock rounds are bounded and cheap (DECISIONS 73): they run only while a drop is held that
/// has not ended or within `DropRules.clockSyncWindow` of organizer activity; never from 1 s
/// before a held drop's `fireAt` until it ends; only while the phone takes part and the engine
/// runs; and the correction one neighbour can impose is capped.
@Suite struct ClockSyncBoundsTests {
    typealias Phone = ClockSyncTests.Phone
    static let organizer = ClockSyncTests.organizer
    static let start = ClockSyncTests.start

    // MARK: Helpers

    /// Moves wall clock and scheduler together in steps of 0.5 s, letting the hub's queue settle
    /// after each. `each` runs after every step.
    static func run(_ phone: Phone, for seconds: TimeInterval, each: (() -> Void)? = nil) {
        var elapsed = 0.0
        while elapsed < seconds {
            phone.clock.advance(by: 0.5)
            phone.scheduler.runDue(advancing: 0.5)
            phone.hub.waitUntilIdle()
            phone.scheduler.runDue(advancing: 0)
            phone.hub.waitUntilIdle()
            each?()
            elapsed += 0.5
        }
    }

    static func requests(_ phone: Phone) -> Int {
        phone.sender.frames.filter { item in
            item.frame.header.type == .timeSync
                && TimeSyncMessage(decoding: item.frame.payload)?.kind == .request
        }.count
    }

    static func organizerDrop(fireIn: TimeInterval, duration: TimeInterval = 5, id: UInt64 = 1) throws -> Data {
        try DropRulesTests.organizerDrop(id: id, fireIn: fireIn, duration: duration)
    }

    /// A DJ code valid for two hours from `start`.
    static func djCode() throws -> String {
        let key = Curve25519.Signing.PrivateKey()
        let pass = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation,
            validFrom: start, validUntil: start.addingTimeInterval(7200),
            artistName: "DJ Test", credentials: organizer
        )
        return DropCodec.makeCode(seed: key.rawRepresentation, pass: pass)
    }

    static let link = LinkID(rawValue: "n")

    /// A frame of `type` heard by `phone`, as `DropRulesTests.deliver` does for the other phone type.
    static func deliver(_ payload: Data, as type: MeshFrameType, to phone: Phone) {
        let header = MeshFrameHeader(
            type: type, ttl: 5, sentAtMillis: 1, payloadLength: UInt16(payload.count), senderID: SessionID(rawValue: 7)
        )
        phone.hub.receive(MeshFrame(header: header, payload: payload), at: phone.clock.now())
        phone.hub.waitUntilIdle()
    }

    // MARK: Nothing runs while idle

    @Test func aPhoneWithNoDropAndNoActivityNeverStartsARound() {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        phone.hub.waitUntilIdle()
        #expect(phone.scheduler.pendingCount == 0)
        Self.run(phone, for: 700)
        #expect(phone.sender.frames.isEmpty)
        #expect(phone.scheduler.pendingCount == 0)
    }

    // MARK: A pending drop starts rounds, every 4 to 6 s

    @Test func aHeldDropRunsRoundsEveryFourToSixSecondsUntilItEnds() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        // Heard from a neighbour, fires in 100 s and lasts 5 s.
        Self.deliver(try Self.organizerDrop(fireIn: 100), as: .drop, to: phone)
        Self.run(phone, for: 50)
        let rounds = Self.requests(phone) / 2
        // First round 0.3 to 1 s after the drop, then 4 to 6 s after the end of each round (which
        // lasts 1.5 s): 7 to 9 rounds in 50 s.
        #expect((6...10).contains(rounds), "\(rounds) rounds in 50 s")
    }

    @Test func roundsStopWhenTheDropHasEndedAndTheWindowIsOver() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        Self.deliver(try Self.organizerDrop(fireIn: 10), as: .drop, to: phone)
        // 10 s of waiting, 5 s of drop, then the 10 minutes of the window, then some.
        Self.run(phone, for: 15 + DropRules.clockSyncWindow + 40)
        let atTheEnd = phone.sender.frames.count
        Self.run(phone, for: 300)
        #expect(phone.sender.frames.count == atTheEnd, "requests were sent after the window")
        #expect(phone.scheduler.pendingCount == 0)
    }

    // MARK: Organizer activity opens a window of 10 minutes

    @Test func unlockingADjCodeOpensTheWindowAndOnlyThat() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        #expect(phone.hub.unlock(code: try Self.djCode()))
        phone.hub.waitUntilIdle()
        Self.run(phone, for: 100)
        let early = Self.requests(phone) / 2
        // Without a drop pending: 20 to 25 s after the end of each round, after a first round 1 to
        // 3 s in: 4 or 5 rounds in 100 s.
        #expect((4...5).contains(early), "\(early) rounds in 100 s")

        Self.run(phone, for: DropRules.clockSyncWindow - 100 + 30)
        let atTheEnd = Self.requests(phone)
        Self.run(phone, for: 300)
        #expect(Self.requests(phone) == atTheEnd)
        #expect(phone.scheduler.pendingCount == 0)
    }

    @Test func aPassOrADropThatDoesNotVerifyOpensNothing() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        let other = OrganizerCredentials(code: "an organizer of another event")
        let forgedDrop = try DropRulesTests.drop(id: 9, fireIn: 100) { try other.sign($0) }
        let key = Curve25519.Signing.PrivateKey()
        let forgedPass = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation, validFrom: Self.start,
            validUntil: Self.start.addingTimeInterval(3600), artistName: "X", credentials: other
        )
        Self.deliver(forgedDrop, as: .drop, to: phone)
        Self.deliver(forgedPass, as: .dropPass, to: phone)
        Self.run(phone, for: 60)
        #expect(phone.sender.frames.isEmpty)
        #expect(phone.scheduler.pendingCount == 0)
    }

    @Test func anOldDropAndAnExpiredPassOpenNothing() throws {
        let phone = Phone(clockAt: Self.start.addingTimeInterval(300))
        phone.hub.neighbourReady(Self.link)
        // Fired and ended long ago; a pass that ran out.
        let old = try DropRulesTests.organizerDrop(id: 3, fireIn: 10)
        let key = Curve25519.Signing.PrivateKey()
        let expired = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation, validFrom: Self.start.addingTimeInterval(-7200),
            validUntil: Self.start.addingTimeInterval(100), artistName: "X", credentials: Self.organizer
        )
        Self.deliver(old, as: .drop, to: phone)
        Self.deliver(expired, as: .dropPass, to: phone)
        Self.run(phone, for: 60)
        #expect(phone.sender.frames.isEmpty)
    }

    // MARK: Never while a drop is about to fire or firing

    @Test func noRequestFromOneSecondBeforeFireAtUntilTheDropEnds() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        Self.deliver(try Self.organizerDrop(fireIn: 30, duration: 10), as: .drop, to: phone)
        var inside = 0
        var outside = 0
        var last = phone.sender.frames.count
        Self.run(phone, for: 60) {
            let count = phone.sender.frames.count
            let seconds = phone.clock.now().timeIntervalSince(Self.start)
            if seconds >= 29, seconds < 40 {
                inside += count - last
            } else {
                outside += count - last
            }
            last = count
        }
        #expect(inside == 0, "\(inside) frames sent from 1 s before fireAt until the end")
        #expect(outside > 0)
    }

    @Test func noCorrectionIsAppliedWhileADropIsAboutToFire() throws {
        // A neighbour 0.8 s behind answers; this phone holds a drop firing in 20 s.
        let phone = Phone(clockAt: Self.start.addingTimeInterval(0.8))
        let neighbour = Phone(clockAt: Self.start)
        Self.deliver(try Self.organizerDrop(fireIn: 20), as: .drop, to: phone)

        func round() {
            let before = phone.sender.frames.count
            phone.hub.sendClockRequestForTesting()
            phone.deliver(from: before, to: neighbour, link: LinkID(rawValue: "phone"))
            neighbour.deliver(from: neighbour.sender.frames.count - 1, to: phone, link: LinkID(rawValue: "neighbour"))
            phone.hub.finishClockRoundForTesting()
        }

        // Control: well before the drop the round moves the clock.
        round()
        let moved = phone.hub.clockOffset
        #expect(moved < -0.3)

        // In the last second before fireAt the answers are discarded.
        phone.clock.advance(by: 19.5)
        neighbour.clock.advance(by: 19.5)
        let before = phone.hub.clockOffset
        round()
        #expect(phone.hub.clockOffset == before)
    }

    @Test func aNeighbourDoesNotAnswerWhileADropIsAboutToFire() throws {
        let phone = Phone(clockAt: Self.start)
        let asker = Phone(clockAt: Self.start)
        Self.deliver(try Self.organizerDrop(fireIn: 20), as: .drop, to: phone)
        asker.hub.sendClockRequestForTesting()
        asker.deliver(from: 0, to: phone, link: LinkID(rawValue: "asker"))
        #expect(phone.hub.counters.timeRequestsAnswered == 1)

        phone.clock.advance(by: 19.5)
        asker.hub.sendClockRequestForTesting()
        asker.deliver(from: 1, to: phone, link: LinkID(rawValue: "asker"))
        #expect(phone.hub.counters.timeRequestsAnswered == 1)
    }

    // MARK: The person's switch and the engine

    @Test func aPhoneThatDoesNotTakePartSendsAndAnswersNothing() throws {
        let phone = Phone(clockAt: Self.start)
        let asker = Phone(clockAt: Self.start)
        phone.hub.setParticipation(false)
        phone.hub.neighbourReady(Self.link)
        Self.deliver(try Self.organizerDrop(fireIn: 100), as: .drop, to: phone)
        #expect(phone.hub.unlock(code: try Self.djCode()))
        Self.run(phone, for: 60)
        #expect(phone.sender.frames.isEmpty)

        asker.hub.sendClockRequestForTesting()
        asker.deliver(from: 0, to: phone, link: LinkID(rawValue: "asker"))
        #expect(phone.hub.counters.timeRequestsAnswered == 0)

        // Switched on again, the drop still pending, rounds start.
        phone.hub.setParticipation(true)
        Self.run(phone, for: 20)
        #expect(Self.requests(phone) > 0)
    }

    @Test func rightAfterSwitchingOffNoRoundFiresAndNoTimerStays() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        Self.deliver(try Self.organizerDrop(fireIn: 100), as: .drop, to: phone)
        Self.run(phone, for: 10)
        #expect(Self.requests(phone) > 0)
        phone.hub.setParticipation(false)
        phone.hub.waitUntilIdle()
        let sent = phone.sender.frames.count
        Self.run(phone, for: 30)
        #expect(phone.sender.frames.count == sent)
    }

    @Test func whenTheEngineStopsNoRoundRunsUntilItStartsAgain() throws {
        let phone = Phone(clockAt: Self.start)
        phone.hub.neighbourReady(Self.link)
        Self.deliver(try Self.organizerDrop(fireIn: 100), as: .drop, to: phone)
        Self.run(phone, for: 10)
        #expect(Self.requests(phone) > 0)

        phone.hub.engineStopped()
        phone.hub.waitUntilIdle()
        let sent = phone.sender.frames.count
        Self.run(phone, for: 30)
        #expect(phone.sender.frames.count == sent)

        phone.hub.engineStarted()
        Self.run(phone, for: 15)
        #expect(phone.sender.frames.count > sent)
    }

    // MARK: Bounded correction

    @Test func oneRoundMovesTheClockByHalfASecondAtMost() {
        var estimator = ClockSyncEstimator()
        estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: 1.8, t3: 1.8, t4: 0)
        estimator.finishRound()
        #expect(abs(estimator.offset - 0.5) < 1e-9)
    }

    @Test func theTotalCorrectionIsTwoSecondsHoweverLongAndHoweverFarTheyLie() {
        var estimator = ClockSyncEstimator()
        for _ in 0..<50 {
            estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: -50, t3: -50, t4: 0)
            estimator.add(link: LinkID(rawValue: "b"), t1: 0, t2: -50, t3: -50, t4: 0)
            estimator.finishRound()
        }
        #expect(estimator.offset == -2)
        #expect(ClockSyncEstimator.maxCorrection == 2)
    }

    @Test func aNeighbourFarFromTheOthersIsIgnoredWhenThereAreThreeOrMore() {
        var estimator = ClockSyncEstimator()
        estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.10, t3: 0.10, t4: 0)
        estimator.add(link: LinkID(rawValue: "b"), t1: 0, t2: 0.12, t3: 0.12, t4: 0)
        estimator.add(link: LinkID(rawValue: "c"), t1: 0, t2: 0.14, t3: 0.14, t4: 0)
        // Three liars at the same wrong time would win; one or two outliers do not.
        estimator.add(link: LinkID(rawValue: "x"), t1: 0, t2: 1.5, t3: 1.5, t4: 0)
        estimator.finishRound()
        #expect(estimator.lastRoundNeighbours == 3)
        // Median of {0, 0.10, 0.12, 0.14} is 0.11.
        #expect(abs(estimator.offset - 0.11) < 1e-9)
    }

    /// Two liars against one honest neighbour win the median (DECISIONS 78): what holds is the
    /// cap, 0.5 s per round and 2 s in all.
    @Test func twoLiarsAgainstOneHonestNeighbourShiftThePhoneByHalfASecondPerRoundAndTwoSecondsInAll() {
        var estimator = ClockSyncEstimator()
        var previous = 0.0
        for round in 1...12 {
            estimator.add(link: LinkID(rawValue: "liar 1"), t1: 0, t2: 10, t3: 10, t4: 0)
            estimator.add(link: LinkID(rawValue: "liar 2"), t1: 0, t2: 10, t3: 10, t4: 0)
            estimator.add(link: LinkID(rawValue: "honest"), t1: 0, t2: 0, t3: 0, t4: 0)
            estimator.finishRound(neighbours: 3)
            #expect(estimator.offset - previous <= ClockSyncEstimator.maxStep + 1e-9, "round \(round)")
            #expect(abs(estimator.offset) <= ClockSyncEstimator.maxCorrection)
            if round == 1 { #expect(abs(estimator.offset - 0.5) < 1e-9) } // they do win the median
            previous = estimator.offset
        }
        #expect(estimator.offset == 2)
    }

    @Test func oneNeighbourCannotContributeTwoSamplesToOneRound() {
        var estimator = ClockSyncEstimator()
        let neighbour = LinkID(rawValue: "a")
        estimator.add(link: neighbour, t1: 0, t2: 3, t3: 3, t4: 0)
        estimator.add(link: neighbour, t1: 0, t2: 3, t3: 3, t4: 0)
        estimator.finishRound(neighbours: 3)
        // One voice among three neighbours: nothing is applied.
        #expect(estimator.offset == 0)
        #expect(estimator.lastRoundNeighbours == 0)
    }

    @Test func aSingleSampleIsAppliedOnlyWhenThereIsOnlyOneNeighbourAtAll() {
        var alone = ClockSyncEstimator()
        alone.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.3, t3: 0.3, t4: 0)
        alone.finishRound(neighbours: 1)
        #expect(abs(alone.offset - 0.15) < 1e-9)

        var among = ClockSyncEstimator()
        among.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.3, t3: 0.3, t4: 0)
        among.finishRound(neighbours: 2)
        #expect(among.offset == 0)

        // Two distinct neighbours are enough.
        var two = ClockSyncEstimator()
        two.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.3, t3: 0.3, t4: 0)
        two.add(link: LinkID(rawValue: "b"), t1: 0, t2: 0.3, t3: 0.3, t4: 0)
        two.finishRound(neighbours: 5)
        #expect(abs(two.offset - 0.3) < 1e-9)
    }

    @Test func theHubCountsTheNeighboursThePhoneHasNotOnlyTheOnesThatAnswered() {
        let fast = Phone(clockAt: Self.start.addingTimeInterval(0.8))
        let slow = Phone(clockAt: Self.start)
        fast.sender.neighbours = 3 // two others did not answer in time
        fast.hub.sendClockRequestForTesting()
        fast.deliver(from: 0, to: slow, link: LinkID(rawValue: "fast"))
        slow.deliver(from: 0, to: fast, link: LinkID(rawValue: "slow"))
        #expect(fast.hub.counters.timeSamples == 1)
        fast.hub.finishClockRoundForTesting()
        #expect(fast.hub.clockOffset == 0)
    }

    @Test func aPhoneAnswersAtMost30TimeRequestsInASecond() throws {
        let phone = Phone(clockAt: Self.start)
        let asker = Phone(clockAt: Self.start)
        for _ in 0..<40 { asker.hub.sendClockRequestForTesting() }
        asker.deliver(from: 0, to: phone, link: LinkID(rawValue: "asker"))
        #expect(phone.hub.counters.timeRequestsAnswered == DropSyncHub.maxTimeRepliesPerSecond)
        #expect(DropSyncHub.maxTimeRepliesPerSecond == 30)
        #expect(phone.hub.counters.timeIgnored == 10)
        #expect(phone.sender.frames.filter { $0.frame.header.type == .timeSync }.count == 30)

        // A second later the budget is back.
        phone.clock.advance(by: 1.1)
        asker.hub.sendClockRequestForTesting()
        asker.deliver(from: 40, to: phone, link: LinkID(rawValue: "asker"))
        #expect(phone.hub.counters.timeRequestsAnswered == 31)
    }

    @Test func aDiscardedRoundMovesNothing() {
        var estimator = ClockSyncEstimator()
        estimator.add(link: LinkID(rawValue: "a"), t1: 0, t2: 0.3, t3: 0.3, t4: 0)
        estimator.discardRound()
        estimator.finishRound()
        #expect(estimator.offset == 0)
    }

    @Test func aDropIsMovedByTheCorrectionByHalfASecondAtMostPerRound() throws {
        // The neighbour is 3 s behind: more than the cap in one round.
        let phone = Phone(clockAt: Self.start.addingTimeInterval(3))
        let neighbour = Phone(clockAt: Self.start)
        let raw = try DropRulesTests.organizerDrop(fireIn: 600)
        Self.deliver(raw, as: .drop, to: phone)
        let firesAt = try #require(phone.hub.currentDrops().first).fireAt

        let before = phone.sender.frames.count
        phone.hub.sendClockRequestForTesting()
        phone.deliver(from: before, to: neighbour, link: LinkID(rawValue: "phone"))
        neighbour.deliver(from: 0, to: phone, link: LinkID(rawValue: "neighbour"))
        phone.hub.finishClockRoundForTesting()

        let moved = try #require(phone.hub.currentDrops().first).fireAt.timeIntervalSince(firesAt)
        #expect(abs(abs(moved) - 0.5) < 0.002, "moved by \(moved) s")
    }

    // MARK: Pass lifetime

    @Test func aPassLastsSixHoursAtMostAndTheDefaultIsOneSet() throws {
        #expect(DropRules.passValidityRange.upperBound == 6 * 3600)
        #expect(DropRules.defaultPassValidity == 2 * 3600)
        #expect(DropRules.passValidityRange.contains(DropRules.defaultPassValidity))
        let phone = DropSyncTests.Phone()
        #expect(throws: DropError.invalidPass) {
            try phone.hub.makePass(artistName: "X", validFor: 6 * 3600 + 1, organizer: Self.organizer)
        }
        #expect(throws: DropError.invalidPass) {
            try phone.hub.makePass(artistName: "X", validFor: 48 * 3600, organizer: Self.organizer)
        }
        let code = try phone.hub.makePass(artistName: "X", validFor: DropRules.defaultPassValidity, organizer: Self.organizer)
        let until = try #require(DropCodec.decodeCode(code, key: Self.organizer.verifyingKey)?.pass.validUntil)
        #expect(abs(until.timeIntervalSince(phone.clock.now()) - DropRules.defaultPassValidity) <= 1)
    }

    @Test func aPassOfMoreThanSixHoursDoesNotVerifyOnAnyPhone() throws {
        let key = Curve25519.Signing.PrivateKey()
        let long = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation, validFrom: Self.start,
            validUntil: Self.start.addingTimeInterval(6 * 3600 + 60), artistName: "X", credentials: Self.organizer
        )
        #expect(DropCodec.decodePass(long, key: Self.organizer.verifyingKey) == nil)
        let ok = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation, validFrom: Self.start,
            validUntil: Self.start.addingTimeInterval(6 * 3600), artistName: "X", credentials: Self.organizer
        )
        #expect(DropCodec.decodePass(ok, key: Self.organizer.verifyingKey) != nil)
    }
}
