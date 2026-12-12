import Foundation
import Testing
@testable import FriendFinderKit

/// Which link belongs to which friend, the Bluetooth signal of that link, and the position
/// borrowed from a friend next to this phone (docs/DECISIONS.md, entries 65 and 66).
@Suite(.timeLimit(.minutes(2))) struct EngineProximityTests {
    private let there = Coordinate(latitude: 44.4300000, longitude: 26.1100000)

    /// Both phones have a good fix, so both send positions; they stay linked.
    private func pair(_ h: EngineHarness) async throws -> (EngineNode, EngineNode, LinkID) {
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(accuracy: 8), on: a)
        h.emitFix(h.fix(latitude: 44.43, longitude: 26.11, accuracy: 8), on: b)
        h.advance(4)
        return (a, b, a.link.linkIDs(to: b.link)[0])
    }

    /// `count` readings of `rssi` on `link` of `node`, 0.5 s apart.
    private func readings(_ h: EngineHarness, _ node: EngineNode, _ link: LinkID, _ rssi: Int, count: Int = 8) {
        for _ in 0..<count {
            node.link.emitSignal(link, rssi: rssi)
            h.advance(0.5)
        }
    }

    // MARK: Which link belongs to which friend

    @Test func aDirectFrameAndASignalGiveAProximity() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        #expect(a.friend(b.memberID)?.isHeardDirectly == true)
        #expect(a.friend(b.memberID)?.proximity == nil) // no reading yet
        readings(h, a, link, -57)
        let proximity = try #require(a.friend(b.memberID)?.proximity)
        #expect(proximity.band == .touching)
        #expect(proximity.lowerMeters < proximity.estimatedMeters && proximity.estimatedMeters < proximity.upperMeters)
        #expect(a.link.signalPriorityHistory.last == [link])
    }

    @Test func theSideWithoutAReadingKnowsTheFriendIsHeardButHasNoBand() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        readings(h, a, link, -57)
        #expect(b.friend(a.memberID)?.isHeardDirectly == true)
        #expect(b.friend(a.memberID)?.proximity == nil)
    }

    @Test func aRelayedFrameNeverCreatesTheMapping() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(b.link, c.link) // c hears a only through b
        h.settle()
        h.emitFix(h.fix(accuracy: 8), on: a)
        h.emitFix(h.fix(accuracy: 8), on: b)
        h.advance(8)
        #expect(c.friend(a.memberID)?.coordinate != nil) // a's position did reach c ...
        #expect(c.friend(a.memberID)?.isHeardDirectly == false) // ... but not directly
        let link = c.link.linkIDs(to: b.link)[0]
        readings(h, c, link, -56)
        #expect(c.friend(a.memberID)?.proximity == nil)
        #expect(c.friend(b.memberID)?.proximity?.band == .touching)
        #expect(c.link.signalPriorityHistory.last == [link])
    }

    @Test func aClosedLinkTakesTheProximityAway() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        readings(h, a, link, -57)
        #expect(a.friend(b.memberID)?.proximity != nil)
        h.network.disconnect(a.link, b.link)
        h.settle()
        #expect(a.friend(b.memberID)?.proximity == nil)
        #expect(a.friend(b.memberID)?.isHeardDirectly == false)
        #expect(a.link.signalPriorityHistory.last == [])
    }

    @Test func withoutNewReadingsTheProximityGoesAfterTenSeconds() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        readings(h, a, link, -57)
        h.advance(8)
        #expect(a.friend(b.memberID)?.proximity != nil)
        h.advance(4)
        #expect(a.friend(b.memberID)?.proximity == nil)
        #expect(a.friend(b.memberID)?.isHeardDirectly == true)
    }

    @Test func theFriendsStreamCarriesAProximityChangeAtMostOnceASecond() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        let baselineStart = a.engine.currentFriendsPublishCount()
        h.advance(10)
        let baseline = a.engine.currentFriendsPublishCount() - baselineStart

        let start = a.engine.currentFriendsPublishCount()
        for step in 0..<40 {
            // A signal that swings wildly: the estimate changes with nearly every reading.
            a.link.emitSignal(link, rssi: step % 6 < 3 ? -52 : -88)
            h.advance(0.25)
        }
        let published = a.engine.currentFriendsPublishCount() - start
        #expect(published - baseline <= 11)
        #expect(a.friend(b.memberID)?.proximity != nil)
    }

    @Test func aSteadySignalDoesNotRepublishTheFriends() async throws {
        let h = EngineHarness()
        let (a, _, link) = try await pair(h)
        readings(h, a, link, -62, count: 12)
        let start = a.engine.currentFriendsPublishCount()
        readings(h, a, link, -62, count: 12)
        // Only what the positions themselves cause, not 12 readings' worth.
        #expect(a.engine.currentFriendsPublishCount() - start <= 3)
    }

    // MARK: Borrowed position

    private func poorFix(_ h: EngineHarness, accuracy: Double = 1500) -> LocationFix {
        h.fix(latitude: 45.0, longitude: 27.0, accuracy: accuracy)
    }

    @Test func aPhoneWithAPoorFixBorrowsFromAFriendHeardVeryClose() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        h.advance(1)
        #expect(a.engine.currentSelf().positionSource == .device) // nothing heard yet
        readings(h, a, link, -62)
        let me = a.engine.currentSelf()
        #expect(me.positionSource == .borrowed(from: b.memberID))
        #expect(me.borrowedCoordinate == there)
        #expect((me.borrowedAccuracyMeters ?? 0) >= 31)
        #expect(me.bestCoordinate == there)
        #expect(me.isBorrowed)
        // The own (poor) fix stays visible, but is not the best one.
        #expect(me.coordinate == Coordinate(latitude: 45.0, longitude: 27.0))
        // What goes out is an ordinary fix with the larger accuracy.
        h.advance(4)
        let sent = try #require(b.friend(a.memberID))
        #expect(sent.coordinate == there)
        #expect((sent.accuracyMeters ?? 0) >= 31)
    }

    @Test func aPhoneWithNoFixAtAllBorrowsToo() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(latitude: 44.43, longitude: 26.11, accuracy: 8), on: b)
        h.advance(4)
        let link = a.link.linkIDs(to: b.link)[0]
        readings(h, a, link, -62)
        #expect(a.engine.currentSelf().positionSource == .borrowed(from: b.memberID))
        #expect(a.engine.currentSelf().coordinate == nil)
        h.advance(4)
        #expect(b.friend(a.memberID)?.coordinate == there)
    }

    @Test func borrowingStopsAsSoonAsTheOwnFixIsGoodAgain() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        readings(h, a, link, -62)
        #expect(a.engine.currentSelf().isBorrowed)
        let own = h.fix(latitude: 44.4301, longitude: 26.1101, accuracy: 15)
        h.emitFix(own, on: a)
        let me = a.engine.currentSelf()
        #expect(me.positionSource == .device)
        #expect(me.borrowedCoordinate == nil)
        #expect(me.bestCoordinate == own.coordinate)
        #expect(me.bestAccuracyMeters == 15)
        h.advance(4)
        #expect(b.friend(a.memberID)?.coordinate == own.coordinate)
    }

    @Test func twoGoodFixesThatMerelyDisagreeNeverBorrow() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(h.fix(latitude: 45.0, longitude: 27.0, accuracy: 20), on: a) // far from b, but good
        readings(h, a, link, -57)
        #expect(a.engine.currentSelf().positionSource == .device)
        #expect(a.friend(b.memberID)?.proximity?.band == .touching)
    }

    @Test func aFriendFartherThanVeryCloseLendsNothing() async throws {
        let h = EngineHarness()
        let (a, _, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        readings(h, a, link, -76) // about 6 m: band close
        #expect(a.engine.currentSelf().positionSource == .device)
    }

    @Test func borrowingEndsWhenTheFriendIsNoLongerHeardCloseOrHisFixGetsOld() async throws {
        let h = EngineHarness()
        let (a, _, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        readings(h, a, link, -62)
        #expect(a.engine.currentSelf().isBorrowed)
        // The friend walks away: the signal weakens past "very close" and the hysteresis.
        readings(h, a, link, -80, count: 14)
        #expect(a.engine.currentSelf().positionSource == .device)
    }

    @Test func aDonorWhoseFixIsPoorLendsNothing() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(latitude: 44.43, longitude: 26.11, accuracy: 60), on: b)
        h.advance(4)
        h.emitFix(poorFix(h), on: a)
        readings(h, a, a.link.linkIDs(to: b.link)[0], -62)
        #expect(a.engine.currentSelf().positionSource == .device)
    }

    @Test func aDonorFixOlderThanThirtySecondsLendsNothing() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        // b has not had a new fix for a long time (and keeps its link and signal alive).
        for _ in 0..<70 {
            readings(h, a, link, -62, count: 1)
        }
        #expect(!a.engine.currentSelf().isBorrowed)
        #expect(a.friend(b.memberID)?.proximity?.band == .veryClose)
    }

    @Test func noChainsABorrowedPositionIsNeverLentOn() async throws {
        let h = EngineHarness()
        let (a, _, link) = try await pair(h) // a borrows from b
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(a.link, c.link)
        h.settle()
        h.emitFix(poorFix(h), on: a)
        h.emitFix(poorFix(h), on: c)
        readings(h, a, link, -62)
        #expect(a.engine.currentSelf().isBorrowed)
        h.advance(4)
        // c hears a right next to it, a's position is the borrowed one with its large accuracy.
        let atC = c.link.linkIDs(to: a.link)[0]
        readings(h, c, atC, -57)
        #expect(c.friend(a.memberID)?.proximity?.band == .touching)
        #expect(c.friend(a.memberID)?.coordinate == there)
        #expect(c.engine.currentSelf().positionSource == .device)
    }

    @Test func aPhoneThatIsNotSharingSendsNoBorrowedPosition() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        a.engine.setSharing(false, until: nil)
        h.advance(1)
        readings(h, a, link, -62)
        h.advance(4)
        #expect(b.friend(a.memberID)?.coordinate == nil)
    }

    @Test func borrowingNeedsLocationToBeAllowed() async throws {
        let h = EngineHarness()
        let (a, b, link) = try await pair(h)
        h.emitFix(poorFix(h), on: a)
        a.location.setAuthorization(.denied)
        h.fence()
        readings(h, a, link, -57)
        #expect(a.engine.currentSelf().positionSource == .device)
        #expect(a.friend(b.memberID)?.proximity?.band == .touching)
    }
}
