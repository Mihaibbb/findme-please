import Foundation
import Testing
@testable import FriendFinderKit

/// The value a stream replays first.
func firstValue<Value: Sendable>(_ stream: AsyncStream<Value>) async -> Value? {
    var iterator = stream.makeAsyncIterator()
    return await iterator.next()
}

private let here = Coordinate(latitude: 44.4267674, longitude: 26.1025384)

/// The meeting point frames `node` itself sent on `links`.
private func sentMeetingFrames(_ node: EngineNode, on links: [LinkID]) -> [MeshFrame] {
    node.link.allSentGroupFrames(on: links).filter {
        $0.header.type == .meetingPoint && $0.header.senderID == node.engine.sessionID
    }
}

private func point(_ node: EngineNode) async -> MeetingPoint? {
    await node.engine.currentMeetingPoint()
}

@Suite(.timeLimit(.minutes(1))) struct EngineMeetingPointTests {
    @Test func theStreamReplaysNilAndThenEachChange() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        var iterator = a.engine.meetingPoint.makeAsyncIterator()
        #expect(await iterator.next() == .some(nil))

        await a.engine.setMeetingPoint(here, label: "Poarta 3")
        let shown = try #require(await iterator.next() ?? nil)
        #expect(shown.label == "Poarta 3")
        #expect(shown.isMine)
        #expect(shown.setBy == a.memberID)
        #expect(abs(shown.coordinate.latitude - here.latitude) < 1e-6)
        #expect(shown.expiresAt.timeIntervalSince(shown.setAt) == 6 * 60 * 60)

        await a.engine.clearMeetingPoint()
        #expect(await iterator.next() == .some(nil))
        // A new subscriber starts with the current value.
        #expect(await firstValue(a.engine.meetingPoint) == .some(nil))
        await a.engine.setMeetingPoint(here, label: nil)
        #expect(await firstValue(a.engine.meetingPoint)??.label == nil)
        #expect(await firstValue(a.engine.meetingPoint)??.isMine == true)
    }

    @Test func aPointReachesTheFriendInThreeCopiesAndTheFriendSeesItAsNotMine() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        var atB = b.engine.meetingPoint.makeAsyncIterator()
        #expect(await atB.next() == .some(nil))

        await a.engine.setMeetingPoint(here, label: "Fântâna")
        h.settle()
        #expect(sentMeetingFrames(a, on: [link]).count == 1) // the first copy is out when the call returns
        let received = try #require(await atB.next() ?? nil)
        #expect(received.label == "Fântâna")
        #expect(!received.isMine)
        #expect(received.setBy == a.memberID)

        h.advance(4)
        let copies = sentMeetingFrames(a, on: [link])
        #expect(copies.count == 3)
        #expect(Set(copies.map(\.header.sentAtMillis)).count == 3)
        #expect(copies.map(\.header.type) == [.meetingPoint, .meetingPoint, .meetingPoint])
        // The copies are duplicates for the friend: one record, one publication.
        #expect(b.engine.currentMeetingPointCounters()?.accepted == 1)
        #expect(b.engine.currentMeetingPointCounters()?.duplicates == 2)
        #expect(a.engine.currentMeetingPointCounters()?.sent == 1)
    }

    @Test func clearingReachesTheFriendAndALateCopyOfThePointCannotBringItBack() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let key = try #require(a.engine.currentInvite()?.key)
        await a.engine.setMeetingPoint(here, label: nil)
        h.advance(4)
        #expect(await point(b) != nil)
        let oldFrames = sentMeetingFrames(a, on: a.link.linkIDs(to: b.link))

        h.advance(1)
        await a.engine.clearMeetingPoint()
        h.advance(4)
        #expect(await point(b) == nil)
        #expect(await point(a) == nil)

        // The old point arrives again, in a fresh frame (as another member would resend it).
        let older = try MeetingPointPacket(decoding: openMeeting(oldFrames[0], key: key))
        let late = try sealedFrame(.meetingPoint(older), key: key, sentAtMillis: h.nowMillis)
        b.engine.ingestForTesting(late)
        #expect(await point(b) == nil)
        #expect(b.engine.currentMeetingPointCounters()?.stale == 1)
        // Clearing again with nothing held sends nothing.
        let sentBefore = a.engine.currentMeetingPointCounters()?.sent
        await a.engine.clearMeetingPoint()
        #expect(a.engine.currentMeetingPointCounters()?.sent == sentBefore)
    }

    private func openMeeting(_ frame: MeshFrame, key: GroupKey) throws -> Data {
        let cipher = GroupCipher(key: key)
        let tag = try #require(frame.groupTag)
        let sealed = try #require(frame.sealedBox)
        return try cipher.open(sealed, authenticating: frame.header.authenticatedData(with: tag))
    }

    @Test func theLastWriterWinsWhateverTheOrderOfArrival() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.network.connect(a.link, c.link)
        h.settle()
        await a.engine.setMeetingPoint(here, label: "A")
        h.advance(1)
        await b.engine.setMeetingPoint(Coordinate(latitude: 44.43, longitude: 26.11), label: "B")
        h.advance(5)
        #expect(await point(a)?.label == "B")
        #expect(await point(b)?.label == "B")
        #expect(await point(c)?.label == "B")
        #expect(await point(c)?.setBy == b.memberID)
        #expect(await point(a)?.isMine == false)
        #expect(await point(b)?.isMine == true)
    }

    @Test func aMemberResendingAnotherMembersPointIsNotDroppedByTheReplayRule() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", displayName: "Nora")
        let key = try #require(node.engine.createGroup().key)
        try await node.engine.start()
        let setter = FriendID(rawValue: 0xA1)
        let now = h.nowMillis
        let first = MeetingPointPacket(setBy: setter, setAtMillis: now - 20_000, coordinate: here, label: "Unu")
        let second = MeetingPointPacket(setBy: setter, setAtMillis: now - 10_000, coordinate: here, label: "Doi")
        // Frames of one sender in a "wrong" order: the resend of the older point has the newest
        // frame time. Rule 6 would have dropped the second, newer point.
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(first), key: key, sentAtMillis: now - 1_000))
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(second), key: key, sentAtMillis: now - 5_000))
        #expect(await point(node)?.label == "Doi")
        #expect(node.engine.currentGroupCounters().replayed == 0)
        #expect(node.engine.currentGroupCounters().meetingPoints == 2)
        // The same record again, resent by somebody else: a duplicate, nothing changes.
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(second), key: key, sentAtMillis: now - 4_000))
        #expect(node.engine.currentMeetingPointCounters()?.duplicates == 1)
        #expect(node.engine.currentGroupCounters().meetingPoints == 2)
    }

    @Test func aFrameFromTheFutureOrFromAnotherGroupIsIgnored() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", displayName: "Nora")
        let key = try #require(node.engine.createGroup().key)
        try await node.engine.start()
        let packet = MeetingPointPacket(setBy: FriendID(rawValue: 7), setAtMillis: h.nowMillis, coordinate: here, label: "")
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(packet), key: key, sentAtMillis: h.nowMillis + 125_000))
        #expect(node.engine.currentGroupCounters().fromTheFuture == 1)
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(packet), key: GroupKey.generate(), sentAtMillis: h.nowMillis))
        #expect(node.engine.currentGroupCounters().otherGroup == 1)
        #expect(await point(node) == nil)

        // A record set in the future (beyond the skew) is refused by the board.
        let ahead = MeetingPointPacket(setBy: FriendID(rawValue: 7), setAtMillis: h.nowMillis + 300_000, coordinate: here, label: "")
        node.engine.ingestForTesting(try sealedFrame(.meetingPoint(ahead), key: key, sentAtMillis: h.nowMillis))
        #expect(await point(node) == nil)
        #expect(node.engine.currentMeetingPointCounters()?.rejected == 1)
    }

    @Test func aMemberWhoJoinsLaterGetsThePointFromAFriendWithinAFewSeconds() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.setMeetingPoint(here, label: "Scena")
        h.advance(5)
        #expect(await point(b)?.label == "Scena")

        let c = h.makeNode("c", displayName: "Cora")
        try c.engine.join(try #require(a.engine.currentInvite()))
        try await c.engine.start()
        h.settle()
        h.network.disconnect(a.link, b.link) // c hears only b, who did not set the point
        h.network.connect(b.link, c.link)
        h.settle()
        #expect(await point(c) == nil)
        h.advance(4)
        let received = try #require(await point(c))
        #expect(received.label == "Scena")
        #expect(received.setBy == a.memberID)
        #expect(!received.isMine)
    }

    @Test func theHeldPointIsSentAgainAboutEveryMinuteToThoseInRange() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.setMeetingPoint(here, label: nil)
        h.advance(4)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let afterBurst = sentMeetingFrames(a, on: [link]).count
        #expect(afterBurst == 3)
        h.advance(30)
        #expect(sentMeetingFrames(a, on: [link]).count == afterBurst) // nothing for a while
        h.advance(60)
        // One resend by a or by b (whoever's timer ran out first; each hearing the other pushes its
        // own turn back), not one each: the burst's two duplicates at b plus the resend at its peer.
        let sent = (a.engine.currentMeetingPointCounters()?.sent ?? 0) + (b.engine.currentMeetingPointCounters()?.sent ?? 0)
        let duplicates = (a.engine.currentMeetingPointCounters()?.duplicates ?? 0)
            + (b.engine.currentMeetingPointCounters()?.duplicates ?? 0)
        #expect(sent == 2) // the local set, then one resend in the 94 s
        #expect(duplicates == 3)
    }

    @Test func aPointTravelsOverTheInternetOnly() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        await a.engine.setMeetingPoint(here, label: "Intrarea")
        await h.settleAsync()
        await h.advanceAsync(8)
        #expect(await point(c)?.label == "Intrarea")
        let stored = storedPackets(h, client: "a", key: key).filter { $0.frame.header.type == .meetingPoint }
        #expect(stored.count >= 3)

        await c.engine.clearMeetingPoint()
        await h.advanceAsync(8)
        #expect(await point(a) == nil)
    }

    @Test func aPointFromTheInternetReachesBluetoothNeighboursWithoutWaitingForTheNextRound() async throws {
        // A frame fetched from the internet is never sent over Bluetooth (decision 15), but the
        // phone that fetched a new point tells its neighbours within a few seconds with its own frame.
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        let c = h.makeNode("c", displayName: "Cora")
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        for node in [a, b, c] { try await node.engine.start() }
        h.network.connect(b.link, c.link)
        await h.settleAsync()
        await a.engine.setMeetingPoint(here, label: nil)
        await h.advanceAsync(8)
        #expect(await point(b) != nil) // fetched within the 5 s read interval
        await h.advanceAsync(4) // and 1 to 3 s later b tells c
        #expect(await point(c) != nil)
        #expect(await point(c)?.setBy == a.memberID)
    }

    @Test func copiesFromTheInternetDoNotKeepAPhoneFromTellingItsBluetoothNeighboursAgain() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        let c = h.makeNode("c", displayName: "Cora")
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        for node in [a, b, c] { try await node.engine.start() }
        await h.settleAsync()
        await a.engine.setMeetingPoint(here, label: nil)
        await h.advanceAsync(8)
        // c arrives later, near b only.
        h.network.connect(b.link, c.link)
        await h.settleAsync()
        // a keeps refreshing the internet every minute; b still passes it to c (a new link: 1-3 s).
        await h.advanceAsync(5)
        #expect(await point(c) != nil)
        // And once c has lost it (relaunch of c), b's own round brings it back within the minute.
        c.engine.leaveGroup()
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        #expect(await point(c) == nil)
        await h.advanceAsync(100)
        #expect(await point(c) != nil)
    }

    @Test func aRoundOfResendsSkipsTheInternetWhileSomebodyElseRefreshesIt() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        for node in [a, b] { try await node.engine.start() }
        await h.settleAsync()
        let key = try #require(a.engine.currentInvite()?.key)
        await a.engine.setMeetingPoint(here, label: nil)
        await h.advanceAsync(200)
        let fromA = storedPackets(h, client: "a", key: key).filter { $0.frame.header.type == .meetingPoint }.count
        let fromB = storedPackets(h, client: "b", key: key).filter { $0.frame.header.type == .meetingPoint }.count
        #expect(fromA >= 3 + 2) // the burst and the minute rounds
        #expect(fromB == 0) // b hears a's copies every minute and never needs to publish its own
    }

    @Test func thePointSurvivesARelaunchAndOldStoredStateStillLoads() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore()
        let node = h.makeNode("a", displayName: "Ana", store: store)
        _ = node.engine.createGroup()
        let memberID = node.memberID
        await node.engine.setMeetingPoint(here, label: "Parcare")
        let before = await node.engine.currentMeetingPoint()
        #expect(before != nil)
        #expect(store.stored?.group?.meetingPoint != nil)
        node.engine.stop()
        node.engine = nil
        h.rebuildEngine(node)
        let after = await node.engine.currentMeetingPoint()
        #expect(after == before)
        #expect(after?.isMine == true)
        #expect(after?.setBy == memberID)
        #expect(await firstValue(node.engine.meetingPoint)??.label == "Parcare")

        // State written before the field existed has no `meetingPoint` key and still loads.
        let legacy = """
        {"displayName":"Ana","group":{"key":"\(Data(0..<32).base64EncodedString())","memberID":42,"inviterName":"Ana"},\
        "knownFriends":[],"isSharing":true,"wasRunning":false}
        """
        let decoded = try JSONDecoder().decode(PersistedState.self, from: Data(legacy.utf8))
        #expect(decoded.group?.memberID == 42)
        #expect(decoded.group?.meetingPoint == nil)
        let legacyNode = h.makeNode("legacy", store: InMemoryGroupStore(decoded))
        #expect(legacyNode.engine.currentStatus().group?.myID == FriendID(rawValue: 42))
        #expect(await point(legacyNode) == nil)
    }

    @Test func leavingTheGroupForgetsThePointAndAnotherGroupStartsEmpty() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore()
        let a = h.makeNode("a", displayName: "Ana", store: store)
        _ = a.engine.createGroup()
        try await a.engine.start()
        await a.engine.setMeetingPoint(here, label: nil)
        #expect(await point(a) != nil)
        a.engine.leaveGroup()
        #expect(await point(a) == nil)
        #expect(await firstValue(a.engine.meetingPoint) == .some(nil))
        #expect(store.stored?.group == nil)
        // No group: setting does nothing.
        await a.engine.setMeetingPoint(here, label: nil)
        #expect(await point(a) == nil)
        _ = a.engine.createGroup()
        #expect(await point(a) == nil)
        #expect(store.stored?.group?.meetingPoint == nil)
    }

    @Test func thePointExpiresAfterSixHoursRunningOrStopped() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.setMeetingPoint(here, label: nil)
        h.advance(4)
        #expect(await point(b) != nil)
        var iterator = b.engine.meetingPoint.makeAsyncIterator()
        _ = await iterator.next()
        b.engine.stop()
        h.advance(6 * 60 * 60 + 5)
        #expect(await point(b) == nil)
        #expect(await iterator.next() == .some(nil)) // published at the expiry although stopped
        #expect(await point(a) == nil)
        // Nothing is persisted as shown any more: a relaunch shows nothing either.
        #expect(await firstValue(b.engine.meetingPoint) == .some(nil))
    }

    @Test func aPointSetWhileStoppedIsShownAndGoesOutOnceRunning() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        a.engine.stop()
        await a.engine.setMeetingPoint(here, label: "Acasă")
        #expect(await point(a)?.label == "Acasă")
        h.advance(5)
        #expect(await point(b) == nil)
        try await a.engine.start()
        h.settle()
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(4)
        #expect(await point(b)?.label == "Acasă")
    }

    @Test func nothingAboutThePointIsLogged() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        await a.engine.setMeetingPoint(here, label: "Secretul")
        h.advance(4)
        for node in [a, b] {
            let log = node.engine.currentDiagnostics().recentLog.joined(separator: "\n")
            #expect(!log.contains("44.4"))
            #expect(!log.contains("26.1"))
            #expect(!log.contains("Secretul"))
            #expect(log.contains("meeting point"))
        }
    }

    @Test func aCoordinateThatCannotBeSentChangesNothing() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        await a.engine.setMeetingPoint(Coordinate(latitude: 91, longitude: 0), label: nil)
        await a.engine.setMeetingPoint(Coordinate(latitude: .nan, longitude: 0), label: nil)
        #expect(await point(a) == nil)
        #expect(a.engine.currentMeetingPointCounters()?.sent == 0)
    }
}
