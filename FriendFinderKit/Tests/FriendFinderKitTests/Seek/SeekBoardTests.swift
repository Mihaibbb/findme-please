import Foundation
import Testing
@testable import FriendFinderKit

private let me = FriendID(rawValue: 0xA1)
private let ben = FriendID(rawValue: 0xB2)
private let cora = FriendID(rawValue: 0xC3)
private let dan = FriendID(rawValue: 0xD4)
private let t0 = Date(timeIntervalSince1970: 1_797_076_800)

private func at(_ offset: TimeInterval) -> Date { t0.addingTimeInterval(offset) }

private func makeBoard(config: SeekConfig = .standard, seed: UInt64 = 5) -> SeekBoard {
    SeekBoard(me: me, config: config, random: SplitMix64(seed: seed))
}

private func seeking(from: FriendID, nonce: UInt32 = 100, to: FriendID = me) -> SeekPacket {
    SeekPacket(from: from, to: to, kind: .seeking, nonce: nonce)
}

private func kinds(_ outgoing: SeekBoard.Outgoing) -> [SeekPacket.Kind] { outgoing.packets.map(\.kind) }

@Suite struct SeekBoardOutgoingTests {
    @Test func startingSendsASeekingBurstToTheFriend() throws {
        let board = makeBoard()
        let update = board.startSeeking(ben, now: t0)
        let packet = try #require(update.outgoing.packets.first)
        #expect(update.outgoing.packets.count == 1)
        #expect(packet.kind == .seeking)
        #expect(packet.from == me)
        #expect(packet.to == ben)
        #expect(update.outgoing.burst == SeekBoard.Burst(count: 3, spacing: 1.5))
        #expect(update.outgoing.burst?.copyDelays == [1.5, 3.0])
        #expect(update.seekingChanged)
        #expect(board.seekState == SeekState(friend: ben, startedAt: t0, seenAt: nil))
        #expect(board.counters.started == 1)
    }

    @Test func seekingOneselfDoesNothing() {
        let board = makeBoard()
        let update = board.startSeeking(me, now: t0)
        #expect(update == SeekBoard.Update())
        #expect(board.seekState == nil)
    }

    @Test func itSendsOneCopyEveryFifteenSecondsWithTheSameNonce() throws {
        let board = makeBoard()
        let first = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        #expect(board.tick(now: at(3)).outgoing.isEmpty)
        #expect(board.tick(now: at(14.9)).outgoing.isEmpty)
        let refresh = board.tick(now: at(15))
        #expect(refresh.outgoing.packets == [first])
        #expect(refresh.outgoing.burst == nil)
        #expect(board.tick(now: at(16)).outgoing.isEmpty)
        #expect(board.tick(now: at(30.5)).outgoing.packets == [first])
        // A tick that is late sends one copy, not the ones it missed.
        #expect(board.tick(now: at(100)).outgoing.packets == [first])
        #expect(board.tick(now: at(101)).outgoing.isEmpty)
        #expect(board.counters.refreshesSent == 3)
    }

    @Test func aNewSearchHasANewNonce() throws {
        let board = makeBoard()
        let first = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        _ = board.stopSeeking(now: at(1))
        let second = try #require(board.startSeeking(ben, now: at(2)).outgoing.packets.first)
        #expect(first.nonce != second.nonce)
    }

    @Test func startingForTheSameFriendAgainChangesNothing() {
        let board = makeBoard()
        _ = board.startSeeking(ben, now: t0)
        let again = board.startSeeking(ben, now: at(5))
        #expect(again == SeekBoard.Update())
        #expect(board.seekState?.startedAt == t0)
    }

    @Test func startingForAnotherFriendTellsTheOldOneItStopped() throws {
        let board = makeBoard()
        let old = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        let update = board.startSeeking(cora, now: at(5))
        #expect(kinds(update.outgoing) == [.stopped, .seeking])
        #expect(update.outgoing.packets[0] == SeekPacket(from: me, to: ben, kind: .stopped, nonce: old.nonce))
        #expect(update.outgoing.packets[1].to == cora)
        #expect(update.outgoing.packets[1].nonce != old.nonce)
        #expect(update.outgoing.burst == .standard)
        #expect(board.seekState == SeekState(friend: cora, startedAt: at(5), seenAt: nil))
        // The refresh goes to the new friend only.
        #expect(board.tick(now: at(20)).outgoing.packets.map(\.to) == [cora])
    }

    @Test func stoppingSendsAStoppedBurstAndClearsTheState() throws {
        let board = makeBoard()
        let seekingPacket = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        let update = board.stopSeeking(now: at(4))
        #expect(update.outgoing.packets == [SeekPacket(from: me, to: ben, kind: .stopped, nonce: seekingPacket.nonce)])
        #expect(update.outgoing.burst == .standard)
        #expect(update.seekingChanged)
        #expect(board.seekState == nil)
        #expect(board.tick(now: at(40)).outgoing.isEmpty)
        // Nothing to stop.
        #expect(board.stopSeeking(now: at(5)) == SeekBoard.Update())
    }

    @Test func aSearchStopsByItselfAfterTenMinutes() throws {
        let board = makeBoard()
        let packet = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        var refreshes = 0
        var now: TimeInterval = 3
        while now < 600 {
            if !board.tick(now: at(now)).outgoing.isEmpty { refreshes += 1 }
            now += 3
        }
        #expect(refreshes == 39) // 15, 30, ... 585
        #expect(board.seekState != nil)
        let end = board.tick(now: at(600))
        #expect(end.outgoing.packets == [SeekPacket(from: me, to: ben, kind: .stopped, nonce: packet.nonce)])
        #expect(end.outgoing.burst == .standard)
        #expect(end.seekingChanged)
        #expect(board.seekState == nil)
        #expect(board.counters.timedOut == 1)
        #expect(board.tick(now: at(615)).outgoing.isEmpty)
    }

    @Test func aClockThatWentBackDoesNotFreezeTheRefresh() {
        let board = makeBoard()
        _ = board.startSeeking(ben, now: at(1000))
        // The clock is now far before the start: the refresh is brought back, not lost for hours.
        #expect(board.tick(now: at(0)).outgoing.isEmpty)
        #expect(board.tick(now: at(15.5)).outgoing.packets.count == 1)
    }
}

@Suite struct SeekBoardIncomingTests {
    @Test func aSeekingPacketForMeIsRecordedAndReportedOnce() {
        let board = makeBoard()
        let update = board.handle(seeking(from: ben), now: at(1))
        #expect(update.events == [.received(from: ben)])
        #expect(update.incomingChanged)
        #expect(board.incoming(now: at(1)) == [IncomingSeek(from: ben, receivedAt: at(1), acknowledged: false)])
        // The burst copies and the refreshes: no second event, the first receipt time stays.
        for offset in [2.5, 4.0, 16.0, 31.0] {
            let again = board.handle(seeking(from: ben), now: at(offset))
            #expect(again.events.isEmpty)
            #expect(!again.incomingChanged)
        }
        #expect(board.incoming(now: at(31)) == [IncomingSeek(from: ben, receivedAt: at(1), acknowledged: false)])
        #expect(board.counters.received == 1)
        #expect(board.counters.refreshesReceived == 4)
    }

    @Test func aNewNonceIsANewSearchWithANewEvent() {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben, nonce: 1), now: at(0))
        _ = board.handle(SeekPacket(from: ben, to: me, kind: .stopped, nonce: 1), now: at(5))
        #expect(board.incoming(now: at(5)).isEmpty)
        let update = board.handle(seeking(from: ben, nonce: 2), now: at(60))
        #expect(update.events == [.received(from: ben)])
        #expect(board.incoming(now: at(60)) == [IncomingSeek(from: ben, receivedAt: at(60), acknowledged: false)])
    }

    @Test func aPacketNotForMeOrFromMeIsIgnored() {
        let board = makeBoard()
        #expect(board.handle(seeking(from: ben, to: cora), now: at(0)) == SeekBoard.Update())
        #expect(board.handle(seeking(from: me, to: me), now: at(0)) == SeekBoard.Update())
        #expect(board.incoming(now: at(0)).isEmpty)
        #expect(board.counters.ignored == 2)
    }

    @Test func anEntryGoesTwoMinutesAfterTheLastRefresh() {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben), now: at(0))
        _ = board.handle(seeking(from: ben), now: at(15))
        #expect(board.nextIncomingExpiry(now: at(16)) == at(135))
        #expect(board.incoming(now: at(134.9)).count == 1)
        #expect(board.incoming(now: at(135)).isEmpty)
        #expect(board.nextIncomingExpiry(now: at(136)) == nil)
        // A refresh that arrives later (the seeker was out of range) shows it again, with no
        // second event.
        let late = board.handle(seeking(from: ben), now: at(400))
        #expect(late.events.isEmpty)
        #expect(late.incomingChanged)
        #expect(board.incoming(now: at(400)) == [IncomingSeek(from: ben, receivedAt: at(0), acknowledged: false)])
    }

    @Test func stoppedRemovesTheEntryOfThatSearchOnly() {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben, nonce: 7), now: at(0))
        let wrong = board.handle(SeekPacket(from: ben, to: me, kind: .stopped, nonce: 8), now: at(1))
        #expect(!wrong.incomingChanged)
        #expect(board.incoming(now: at(1)).count == 1)
        let right = board.handle(SeekPacket(from: ben, to: me, kind: .stopped, nonce: 7), now: at(2))
        #expect(right.incomingChanged)
        #expect(board.incoming(now: at(2)).isEmpty)
        // A late copy of the search does not bring it back and is not reported.
        let late = board.handle(seeking(from: ben, nonce: 7), now: at(3))
        #expect(late.events.isEmpty)
        #expect(board.incoming(now: at(3)).isEmpty)
    }

    @Test func stoppedThatOvertookTheSeekingKeepsTheSearchAway() {
        let board = makeBoard()
        _ = board.handle(SeekPacket(from: ben, to: me, kind: .stopped, nonce: 9), now: at(0))
        let update = board.handle(seeking(from: ben, nonce: 9), now: at(0.5))
        #expect(update.events.isEmpty)
        #expect(board.incoming(now: at(0.5)).isEmpty)
    }

    @Test func manySeekersAreListedNewestFirst() {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben), now: at(0))
        _ = board.handle(seeking(from: cora), now: at(10))
        _ = board.handle(seeking(from: dan), now: at(20))
        #expect(board.incoming(now: at(21)).map(\.from) == [dan, cora, ben])
        // Ben stops; Cora expires; Dan stays.
        _ = board.handle(SeekPacket(from: ben, to: me, kind: .stopped, nonce: 100), now: at(21))
        #expect(board.incoming(now: at(131)).map(\.from) == [dan])
        #expect(board.incoming(now: at(139)).map(\.from) == [dan])
        #expect(board.incoming(now: at(141)).isEmpty)
    }

    @Test func acknowledgingSendsSeenWithTheSeekersNonceOnce() throws {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben, nonce: 4242), now: at(0))
        let update = board.acknowledge(from: ben, now: at(5))
        #expect(update.outgoing.packets == [SeekPacket(from: me, to: ben, kind: .seen, nonce: 4242)])
        #expect(update.outgoing.burst == .standard)
        #expect(update.incomingChanged)
        #expect(board.incoming(now: at(5)) == [IncomingSeek(from: ben, receivedAt: at(0), acknowledged: true)])
        // The second call, from the app or from a double tap, sends nothing.
        #expect(board.acknowledge(from: ben, now: at(6)) == SeekBoard.Update())
        // A friend who is not looking for me, or whose search expired.
        #expect(board.acknowledge(from: cora, now: at(6)) == SeekBoard.Update())
        _ = board.handle(seeking(from: cora, nonce: 1), now: at(10))
        #expect(board.acknowledge(from: cora, now: at(200)) == SeekBoard.Update())
    }

    @Test func aRefreshOfAnAcknowledgedSearchGetsOneSeenCopyAtMostEveryTenSeconds() {
        let board = makeBoard()
        _ = board.handle(seeking(from: ben, nonce: 6), now: at(0))
        _ = board.acknowledge(from: ben, now: at(1))
        let first = board.handle(seeking(from: ben, nonce: 6), now: at(15))
        #expect(first.outgoing.packets == [SeekPacket(from: me, to: ben, kind: .seen, nonce: 6)])
        #expect(first.outgoing.burst == nil)
        #expect(first.events.isEmpty)
        #expect(board.handle(seeking(from: ben, nonce: 6), now: at(18)).outgoing.isEmpty) // a burst copy
        #expect(board.handle(seeking(from: ben, nonce: 6), now: at(30)).outgoing.packets.count == 1)
        // A search that was not acknowledged gets no such answer.
        _ = board.handle(seeking(from: cora, nonce: 1), now: at(0))
        #expect(board.handle(seeking(from: cora, nonce: 1), now: at(15)).outgoing.isEmpty)
    }

    @Test func memoryIsBoundedAndForgetsOldSearches() {
        var config = SeekConfig.standard
        config.memoryCapacity = 4
        let board = makeBoard(config: config)
        for index in 0..<10 {
            _ = board.handle(seeking(from: FriendID(rawValue: UInt64(1000 + index))), now: at(Double(index)))
        }
        #expect(board.incoming(now: at(10)).count == 4)
        #expect(board.incoming(now: at(10)).first?.from == FriendID(rawValue: 1009))
        // After an hour the memory of a search is gone, so the same nonce counts as new.
        _ = board.handle(seeking(from: ben, nonce: 3), now: at(0))
        _ = board.tick(now: at(3700))
        #expect(board.handle(seeking(from: ben, nonce: 3), now: at(3701)).events == [.received(from: ben)])
    }
}

@Suite struct SeekBoardSeenTests {
    @Test func seenFromTheFriendWithMyNonceMarksTheSearchOnce() throws {
        let board = makeBoard()
        let packet = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        let seen = SeekPacket(from: ben, to: me, kind: .seen, nonce: packet.nonce)
        let update = board.handle(seen, now: at(4))
        #expect(update.events == [.seen(by: ben)])
        #expect(update.seekingChanged)
        #expect(board.seekState == SeekState(friend: ben, startedAt: t0, seenAt: at(4)))
        let again = board.handle(seen, now: at(6))
        #expect(again.events.isEmpty)
        #expect(!again.seekingChanged)
        #expect(board.seekState?.seenAt == at(4))
        #expect(board.counters.seenReceived == 2)
    }

    @Test func seenWithAnotherNonceOrFromAnotherFriendOrWithoutASearchIsIgnored() throws {
        let board = makeBoard()
        #expect(board.handle(SeekPacket(from: ben, to: me, kind: .seen, nonce: 1), now: at(0)).events.isEmpty)
        let packet = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        #expect(board.handle(SeekPacket(from: ben, to: me, kind: .seen, nonce: packet.nonce &+ 1), now: at(1)).events.isEmpty)
        #expect(board.handle(SeekPacket(from: cora, to: me, kind: .seen, nonce: packet.nonce), now: at(1)).events.isEmpty)
        #expect(board.handle(SeekPacket(from: ben, to: cora, kind: .seen, nonce: packet.nonce), now: at(1)).events.isEmpty)
        #expect(board.seekState?.seenAt == nil)
        #expect(board.counters.ignored == 4)
    }

    @Test func theRefreshStopsOnceTheFriendHasSeenIt() throws {
        let board = makeBoard()
        let packet = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        _ = board.handle(SeekPacket(from: ben, to: me, kind: .seen, nonce: packet.nonce), now: at(2))
        #expect(board.tick(now: at(15)).outgoing.isEmpty)
        #expect(board.tick(now: at(300)).outgoing.isEmpty)
        // The search still lasts, for the screen, until it is stopped or runs out.
        #expect(board.seekState?.seenAt == at(2))
        #expect(board.tick(now: at(600)).outgoing.packets.map(\.kind) == [.stopped])
    }

    @Test func startingAgainAfterSeenIsANewSearchForTheSameFriend() throws {
        let board = makeBoard()
        let first = try #require(board.startSeeking(ben, now: t0).outgoing.packets.first)
        _ = board.handle(SeekPacket(from: ben, to: me, kind: .seen, nonce: first.nonce), now: at(2))
        let update = board.startSeeking(ben, now: at(30))
        #expect(kinds(update.outgoing) == [.stopped, .seeking])
        #expect(update.outgoing.packets[1].nonce != first.nonce)
        #expect(board.seekState == SeekState(friend: ben, startedAt: at(30), seenAt: nil))
    }

    @Test func resetForgetsEverything() {
        let board = makeBoard()
        _ = board.startSeeking(ben, now: t0)
        _ = board.handle(seeking(from: cora), now: t0)
        board.reset()
        #expect(board.seekState == nil)
        #expect(board.incoming(now: t0).isEmpty)
        #expect(board.counters == SeekBoard.Counters())
        #expect(board.handle(seeking(from: cora), now: t0).events == [.received(from: cora)])
    }
}
