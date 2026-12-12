import Foundation
import Testing
@testable import FriendFinderKit

/// Two phones with a UWB radio each, in one group, linked by Bluetooth.
private func makeRangingPair(_ h: EngineHarness, connect: Bool = true) async throws -> (EngineNode, EngineNode) {
    let a = h.makeNode("a", displayName: "Ana", ranging: FakeRanging(seed: 1))
    let b = h.makeNode("b", displayName: "Bogdan", ranging: FakeRanging(seed: 2))
    let invite = a.engine.createGroup()
    try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
    try await a.engine.start()
    try await b.engine.start()
    h.settle()
    if connect {
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(3) // positions: each has heard the other, so they are friends
    }
    return (a, b)
}

private func state(_ node: EngineNode) async -> PrecisionState {
    await firstValue(node.engine.precision) ?? .idle
}

/// The precision frames `node` itself sent on `links`.
private func sentPrecision(_ node: EngineNode, on links: [LinkID]) -> [MeshFrame] {
    node.link.allSentGroupFrames(on: links).filter {
        $0.header.type == .precision && $0.header.senderID == node.engine.sessionID
    }
}

private func sentPrecisionPackets(_ node: EngineNode, on links: [LinkID], key: GroupKey) -> [PrecisionPacket] {
    let cipher = GroupCipher(key: key)
    return sentPrecision(node, on: links).compactMap {
        guard case .packet(.precision(let packet)) = PacketSealer.open($0, cipher: cipher) else { return nil }
        return packet
    }
}

private func measurement(_ node: EngineNode, distance: Double, direction: Double? = nil) {
    node.ranging?.emit(.measurement(distanceMeters: distance, directionDegrees: direction))
    node.engine.waitUntilIdle()
}

@Suite(.timeLimit(.minutes(1))) struct EnginePrecisionTests {
    @Test func askingForThePermissionAheadOfTimeReachesTheRadioAndSendsNothing() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        let radio = try #require(a.ranging)
        #expect(radio.primeCount == 0)
        await a.engine.requestPrecisionPermission()
        await a.engine.requestPrecisionPermission()
        h.settle()
        #expect(radio.primeCount == 2)
        // Priming is local: no session, no token, no packet, no state change.
        #expect(radio.tokensMade.isEmpty)
        #expect(sentPrecisionPackets(a, on: links, key: key).isEmpty)
        #expect(await state(a) == .idle)
    }

    @Test func askingForThePermissionWorksOutsideAGroupAndOnAPhoneWithoutUWB() async throws {
        let h = EngineHarness()
        let lone = h.makeNode("a", displayName: "Ana", ranging: FakeRanging(seed: 1))
        await lone.engine.requestPrecisionPermission()
        #expect(lone.ranging?.primeCount == 1)

        let plain = h.makeNode("b", displayName: "Bogdan", ranging: FakeRanging.unsupported)
        await plain.engine.requestPrecisionPermission()
        #expect(plain.ranging?.primeCount == 1)
        #expect(!plain.engine.isPrecisionSupported)
    }

    @Test func twoPhonesExchangeTokensAndRange() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        #expect(a.engine.isPrecisionSupported)
        #expect(await state(a) == .idle)
        var states = a.engine.precision.makeAsyncIterator()
        #expect(await states.next() == .idle)

        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(await states.next() == PrecisionState(friend: b.memberID, availability: .searching, reading: nil))
        let offers = sentPrecisionPackets(a, on: links, key: key)
        #expect(offers.count == 5) // a 400-byte token in parts of at most 96 bytes
        #expect(offers.allSatisfy { $0.kind == .offer && $0.from == a.memberID && $0.to == b.memberID })
        #expect(Set(offers.map(\.sessionNonce)).count == 1)

        // b answers at once, and both radios run against the other's token.
        let b_ranging = try #require(b.ranging)
        let a_ranging = try #require(a.ranging)
        #expect(b_ranging.begins.count == 1)
        #expect(b_ranging.begins.first?.peerToken == a_ranging.tokensMade.first)
        #expect(a_ranging.begins.count == 1)
        #expect(a_ranging.begins.first?.peerToken == b_ranging.tokensMade.first)
        #expect(await state(b).friend == a.memberID)

        measurement(a, distance: 3.2, direction: 40)
        let ranging = await state(a)
        #expect(ranging.availability == .ranging)
        #expect(ranging.reading?.distanceMeters == 3.2)
        #expect(ranging.reading?.directionDegrees == 40)
        #expect(ranging.reading?.friend == b.memberID)
        #expect(await states.next() == ranging)

        await a.engine.stopPrecisionFinding()
        h.settle()
        #expect(await state(a) == .idle)
        #expect(a_ranging.liveToken == nil)
        // b is told, and its attempt ends.
        #expect(await state(b) == PrecisionState(friend: a.memberID, availability: .unavailable(reason: .friendNotReachable), reading: nil))
        #expect(b_ranging.liveToken == nil)
    }

    @Test func precisionFramesReachNeighboursAndOneRelayAndNoFurther() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let c = h.makeNode("c", displayName: "Cora")
        let d = h.makeNode("d", displayName: "Dan")
        for node in [c, d] {
            try node.engine.join(try #require(a.engine.currentInvite()))
            try await node.engine.start()
        }
        h.network.connect(b.link, c.link)
        h.network.connect(c.link, d.link)
        h.settle()
        await a.engine.startPrecisionFinding(b.memberID)
        h.advance(1)

        let first = try #require(sentPrecision(a, on: a.link.linkIDs(to: b.link)).first)
        #expect(first.header.ttl == 2)
        #expect(first.encoded().count <= MeshFrame.maxEncodedSize)
        // b (a direct neighbour) relays it once, with ttl 1; c, one hop further, does not relay it.
        let onBtoC = b.link.sentFrames(on: try #require(b.link.linkIDs(to: c.link).first))
            .compactMap { try? MeshFrame(decoding: $0) }
            .filter { $0.header.type == .precision && $0.header.senderID == a.engine.sessionID }
        #expect(!onBtoC.isEmpty)
        #expect(onBtoC.allSatisfy { $0.header.ttl == 1 })
        let onCtoD = c.link.sentFrames(on: try #require(c.link.linkIDs(to: d.link).first))
            .compactMap { try? MeshFrame(decoding: $0) }
            .filter { $0.header.type == .precision && $0.header.senderID == a.engine.sessionID }
        #expect(onCtoD.isEmpty)
        // b's answer is relayed once by c in the same way (a is its direct neighbour, d is not).
        let answerAtD = c.link.sentFrames(on: try #require(c.link.linkIDs(to: d.link).first))
            .compactMap { try? MeshFrame(decoding: $0) }
            .filter { $0.header.type == .precision && $0.header.senderID == b.engine.sessionID }
        #expect(!answerAtD.isEmpty)
        #expect(answerAtD.allSatisfy { $0.header.ttl == 1 })
    }

    @Test func precisionNeverGoesToTheInternetOrThroughABridge() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true, ranging: FakeRanging(seed: 1))
        let b = h.makeNode("b", displayName: "Bogdan", internet: true, ranging: FakeRanging(seed: 2))
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await b.engine.start()
        h.network.connect(a.link, b.link)
        await h.settleAsync()
        await h.advanceAsync(10) // each has heard the other
        await a.engine.startPrecisionFinding(b.memberID)
        await h.advanceAsync(12)
        #expect(h.internet.allPackets.contains { ($0.client == "a") })
        for client in ["a", "b"] {
            #expect(!storedFrames(h, client: client).contains { $0.header.type == .precision })
        }
        #expect(await state(b).friend == a.memberID) // it worked over Bluetooth
        // The courier refuses such a frame even when asked: a stored copy would not decode.
        let key = try #require(a.engine.currentInvite()?.key)
        let part = try #require(sentPrecision(a, on: a.link.linkIDs(to: b.link)).first)
        let encoded = InternetPacket.encode(frame: part, bridged: false)
        #expect(throws: InternetPacket.DecodeError.notForTheInternet) { try InternetPacket.decode(encoded) }
        // And an engine that is handed one as if it came from the internet drops it.
        let before = b.engine.currentPrecisionCounters()
        b.engine.ingestForTesting(part, source: .internet)
        #expect(b.engine.currentPrecisionCounters().notFromBluetooth == before.notFromBluetooth + 1)
        _ = key
    }

    @Test func anOfferFromAMemberThisPhoneHasNotHeardIsNotAnswered() async throws {
        let h = EngineHarness()
        let b = h.makeNode("b", displayName: "Bogdan", ranging: FakeRanging(seed: 2))
        let key = try #require(b.engine.createGroup().key)
        try await b.engine.start()
        let stranger = FriendID(rawValue: 0x5717)
        let offer = try #require(PrecisionPacket.parts(
            from: stranger, to: b.memberID, kind: .offer, sessionNonce: 9, token: Data(repeating: 7, count: 100)
        ))
        for part in offer {
            b.engine.ingestForTesting(try sealedFrame(.precision(part), key: key, sentAtMillis: h.nowMillis))
        }
        #expect(b.engine.currentPrecisionCounters().notAFriend == offer.count)
        #expect(b.ranging?.tokensMade.isEmpty == true)
        #expect(b.link.totalSentCount == 0 || sentPrecision(b, on: []).isEmpty)
        #expect(await state(b) == .idle)
    }

    @Test func anOldOrMisaddressedOrFutureOfferIsIgnored() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let token = Data(repeating: 3, count: 150)
        let old = try #require(PrecisionPacket.parts(from: a.memberID, to: b.memberID, kind: .offer, sessionNonce: 1, token: token))
        for part in old {
            b.engine.ingestForTesting(try sealedFrame(.precision(part), key: key, sentAtMillis: h.nowMillis - 31_000))
        }
        #expect(b.engine.currentPrecisionCounters().tooOld == old.count)

        let other = try #require(PrecisionPacket.parts(from: a.memberID, to: FriendID(rawValue: 5), kind: .offer, sessionNonce: 2, token: token))
        for part in other {
            b.engine.ingestForTesting(try sealedFrame(.precision(part), key: key, sentAtMillis: h.nowMillis + 1))
        }
        #expect(b.engine.currentPrecisionCounters().forOthers == other.count)

        let future = try #require(PrecisionPacket.parts(from: a.memberID, to: b.memberID, kind: .offer, sessionNonce: 3, token: token))
        b.engine.ingestForTesting(try sealedFrame(.precision(future[0]), key: key, sentAtMillis: h.nowMillis + 125_000))
        #expect(b.engine.currentGroupCounters().fromTheFuture == 1)
        #expect(b.ranging?.tokensMade.isEmpty == true)
        #expect(await state(b) == .idle)
    }

    @Test func aMemberCannotStartManyRadioSessionsWithManyOffers() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let radio = try #require(b.ranging)
        var sent = 0
        // 50 offers in 5 s from the same friend, each with a new nonce.
        for index in 0..<50 {
            let offer = try #require(PrecisionPacket.parts(
                from: a.memberID, to: b.memberID, kind: .offer, sessionNonce: UInt32(1000 + index),
                token: Data(repeating: UInt8(index), count: 120)
            ))
            for part in offer {
                b.engine.ingestForTesting(try sealedFrame(.precision(part), key: key, sentAtMillis: h.nowMillis + UInt64(sent)))
                sent += 1
            }
            h.advance(0.1)
        }
        #expect(radio.tokensMade.count <= 3) // one new offer per 3 s per friend
        #expect(b.engine.currentPrecisionCounters().rateLimited > 40)
    }

    @Test func aMemberCannotFloodPacketsOfOneOffer() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let offer = try #require(PrecisionPacket.parts(
            from: a.memberID, to: b.memberID, kind: .offer, sessionNonce: 4, token: Data(repeating: 1, count: 100)
        ))
        for index in 0..<200 {
            let part = offer[index % offer.count]
            b.engine.ingestForTesting(try sealedFrame(.precision(part), key: key, sentAtMillis: h.nowMillis + UInt64(index)))
        }
        #expect(b.engine.currentPrecisionCounters().handed == 60)
        #expect(b.engine.currentPrecisionCounters().rateLimited == 140)
        // The window passes: packets are taken again.
        h.advance(11)
        b.engine.ingestForTesting(try sealedFrame(.precision(offer[0]), key: key, sentAtMillis: h.nowMillis))
        #expect(b.engine.currentPrecisionCounters().handed == 61)
    }

    @Test func anOfferIsDeclinedInTheBackgroundAndWhileSharingIsPaused() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        // In the background.
        b.environment.send(.didEnterBackground)
        h.settle()
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(await state(a) == PrecisionState(
            friend: b.memberID, availability: .unavailable(reason: .friendAppInBackground), reading: nil
        ))
        #expect(b.ranging?.tokensMade.isEmpty == true)
        await a.engine.stopPrecisionFinding()
        b.environment.send(.didBecomeActive)
        h.advance(4)

        // Sharing paused.
        b.engine.setSharing(false, until: nil)
        h.settle()
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(await state(a) == PrecisionState(
            friend: b.memberID, availability: .unavailable(reason: .friendNotReachable), reading: nil
        ))
        #expect(b.ranging?.tokensMade.isEmpty == true)
        #expect(b.engine.currentPrecisionCounters().declinedWhilePaused > 0)
        // Resumed: it works.
        b.engine.setSharing(true, until: nil)
        h.advance(4)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(b.ranging?.tokensMade.count == 1)
    }

    @Test func goingToTheBackgroundEndsTheAttemptAndComingBackStartsItAgain() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        measurement(a, distance: 5)
        #expect(await state(a).availability == .ranging)

        a.environment.send(.didEnterBackground)
        h.settle()
        #expect(await state(a) == PrecisionState(
            friend: b.memberID, availability: .unavailable(reason: .appInBackground), reading: nil
        ))
        #expect(await state(b).availability == .unavailable(reason: .friendAppInBackground))
        #expect(a.ranging?.liveToken == nil)

        h.advance(7) // the new offer must not be taken for a flood of the first one
        a.environment.send(.didBecomeActive)
        h.settle()
        #expect(await state(a).availability == .searching)
        #expect(await state(b).friend == a.memberID)
        #expect(a.ranging?.tokensMade.count == 2)
    }

    @Test func aLifecycleEventNeverHeardIsStillNoticedOnTheNextTick() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        a.environment.setActiveWithoutEvent(false)
        h.advance(3)
        #expect(await state(a).availability == .unavailable(reason: .appInBackground))
    }

    @Test func rangingEventsOfAnOldRadioSessionAreIgnored() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        let radio = try #require(a.ranging)
        radio.emit(.measurement(distanceMeters: 1, directionDegrees: nil), generation: radio.generation + 5)
        a.engine.waitUntilIdle()
        #expect(await state(a).availability == .searching)
        radio.emit(.measurement(distanceMeters: 1.5, directionDegrees: nil))
        a.engine.waitUntilIdle()
        #expect(await state(a).reading?.distanceMeters == 1.5)
    }

    @Test func anAttemptEndsWithoutAnswerAfterFifteenSeconds() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h, connect: false)
        // b is not in range and was never heard: the attempt does not even start.
        await a.engine.startPrecisionFinding(b.memberID)
        #expect(await state(a) == .idle)

        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(3)
        b.engine.stop()
        h.settle()
        await a.engine.startPrecisionFinding(b.memberID)
        h.advance(4)
        #expect(await state(a).availability == .searching)
        h.advance(13)
        #expect(await state(a).availability == .unavailable(reason: .friendNotReachable))
    }

    @Test func aPhoneWithoutUWBIsUnsupportedAndNeverFails() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana")
        let b = h.makeNode("b", displayName: "Bogdan")
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await b.engine.start()
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(3)
        #expect(!a.engine.isPrecisionSupported)
        #expect(await state(a) == PrecisionState(friend: nil, availability: .unsupported, reading: nil))
        await a.engine.startPrecisionFinding(b.memberID)
        #expect(await state(a) == PrecisionState(friend: b.memberID, availability: .unsupported, reading: nil))
        await a.engine.stopPrecisionFinding()
        #expect(await state(a) == PrecisionState(friend: nil, availability: .unsupported, reading: nil))
        // An offer from a friend with UWB gets a decline for this phone.
        let friend = h.makeNode("f", displayName: "Fane", ranging: FakeRanging(seed: 3))
        try friend.engine.join(try #require(a.engine.currentInvite()))
        try await friend.engine.start()
        h.network.connect(a.link, friend.link)
        h.settle()
        h.advance(3)
        await friend.engine.startPrecisionFinding(a.memberID)
        h.settle()
        #expect(await state(friend) == PrecisionState(
            friend: a.memberID, availability: .unavailable(reason: .friendUnsupported), reading: nil
        ))
    }

    @Test func leavingTheGroupOrStoppingTheEngineEndsTheAttempt() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        measurement(a, distance: 2)
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        a.engine.stop()
        h.settle()
        #expect(await state(a) == .idle)
        #expect(a.ranging?.liveToken == nil)
        // The friend is handed a stop while the mesh is still up; the link goes down with the
        // engine, so it may not arrive (the friend then gives up after 60 s without a measurement).
        #expect(sentPrecisionPackets(a, on: links, key: key).last?.kind == .stop)

        try await a.engine.start()
        h.settle()
        h.advance(70)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(await state(a).availability == .searching)
        a.engine.leaveGroup()
        #expect(await state(a) == .idle)
        #expect(a.ranging?.liveToken == nil)
        // No group: nothing can start.
        await a.engine.startPrecisionFinding(b.memberID)
        #expect(await state(a) == .idle)
    }

    @Test func leavingTheGroupTellsTheFriendToStop() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        #expect(await state(b).friend == a.memberID)
        #expect(await state(b).availability == .searching)

        a.engine.leaveGroup()
        h.settle()
        #expect(await state(a) == .idle)
        #expect(sentPrecisionPackets(a, on: links, key: key).last?.kind == .stop)
        // The friend does not go on waiting for a measurement that will not come.
        let theirs = await state(b)
        #expect(theirs.availability != .searching)
        #expect(b.ranging?.liveToken == nil)
    }

    @Test func joiningAnotherGroupTellsTheFriendOfTheOldOneToStop() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        let key = try #require(a.engine.currentInvite()?.key)
        let links = a.link.linkIDs(to: b.link)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        let other = h.makeNode("c", displayName: "Cezar", ranging: FakeRanging(seed: 3))
        let invite = other.engine.createGroup()
        try a.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        h.settle()
        #expect(sentPrecisionPackets(a, on: links, key: key).last?.kind == .stop)
        #expect(await state(b).availability != .searching)
    }

    @Test func nothingHappensWhenStoppedOrForAnUnknownFriend() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(FriendID(rawValue: 0x1234))
        #expect(await state(a) == .idle)
        await a.engine.startPrecisionFinding(a.memberID)
        #expect(await state(a) == .idle)
        a.engine.stop()
        await a.engine.startPrecisionFinding(b.memberID)
        #expect(await state(a) == .idle)
        #expect(a.ranging?.tokensMade.isEmpty == true)
    }

    @Test func nothingAboutPrecisionIsLogged() async throws {
        let h = EngineHarness()
        let (a, b) = try await makeRangingPair(h)
        await a.engine.startPrecisionFinding(b.memberID)
        h.settle()
        measurement(a, distance: 1.23, direction: 77)
        await a.engine.stopPrecisionFinding()
        h.advance(3)
        for node in [a, b] {
            let log = node.engine.currentDiagnostics().recentLog.joined(separator: "\n")
            #expect(!log.contains(String(a.memberID.rawValue, radix: 16)))
            #expect(!log.contains("1.23"))
        }
        #expect(a.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix("precision finding started") })
    }
}
