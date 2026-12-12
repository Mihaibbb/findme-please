import Foundation
import Testing
@testable import FriendFinderKit

/// Findings of the crowd and wire review and of the device tests (venue-engine brief, item 7).
@Suite(.timeLimit(.minutes(1))) struct EngineRound4FixTests {
    // MARK: A timed flip is applied when the app becomes active while stopped

    @Test func aFlipDueByTheWallClockIsAppliedWhenTheAppBecomesActive() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        a.engine.stop()
        a.engine.setSharing(false, until: h.clock.now().addingTimeInterval(3600))
        // The phone slept: the wall clock moved, the uptime scheduler did not.
        h.clock.advance(by: 3601)
        #expect(a.engine.currentStatus().isSharing) // derived from the clock
        #expect(a.store.stored?.sharingFlipsAt != nil)
        a.environment.send(.didBecomeActive)
        h.fence()
        #expect(a.store.stored?.isSharing == true)
        #expect(a.store.stored?.sharingFlipsAt == nil)
        var iterator = a.engine.status.makeAsyncIterator()
        let status = try #require(await iterator.next())
        #expect(status.isSharing && status.sharingResumesAt == nil)
    }

    // MARK: A phone in no group keeps being counted

    @Test func aPhoneInNoGroupStaysInTheNearbyCount() async throws {
        let h = EngineHarness()
        let a = try await h.makeListener("a")
        let b = try await h.makeListener("b")
        h.network.connect(a.link, b.link)
        h.settle()
        h.advance(3)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 1)
        h.advance(150)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 1)
        #expect(b.engine.currentStatus().nearbyPhoneCount == 1)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let hellos = a.link.sentHellos(on: link).count
        #expect(hellos >= 5 && hellos <= 7) // one at link-up, then about every 30 s
    }

    @Test func aPhoneInAGroupDoesNotRepeatHello() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.advance(120)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        #expect(a.link.sentHellos(on: link).count == 1)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 1)
    }

    // MARK: Crowd reporting with no group resumes after a relaunch

    @Test(arguments: [(true, true, true), (true, false, false), (false, true, false)])
    func aRelaunchResumesCrowdReportingWithNoGroup(crowdService: Bool, consent: Bool, resumes: Bool) async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore()
        let node = h.makeNode("n", store: store, crowd: crowdService)
        node.engine.setCrowdSharing(consent)
        try await node.engine.start()
        #expect(store.stored?.wasRunning == true)
        node.engine = nil
        h.rebuildEngine(node)
        #expect(node.engine.currentStatus().isRunning == resumes)
        if resumes {
            h.emitFix(h.fix(), on: node)
            await h.settleAsync()
            #expect(node.crowd?.reportCalls.isEmpty == false)
        }
    }

    @Test func aStoreReadableLaterResumesCrowdReportingWithNoGroup() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore(PersistedState(wasRunning: true, crowdSharing: true), available: false)
        let node = h.makeNode("n", store: store, crowd: true)
        #expect(node.engine.currentStatus().isRunning == false)
        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        #expect(node.engine.currentStatus().isRunning)
    }

    // MARK: The consent survives the Keychain encoding

    @Test func crowdConsentSurvivesTheKeychainEncoding() throws {
        let encoded = try JSONEncoder().encode(PersistedState(crowdSharing: true))
        #expect(try JSONDecoder().decode(PersistedState.self, from: encoded).crowdSharing)
        let off = try JSONEncoder().encode(PersistedState(crowdSharing: false))
        #expect(try JSONDecoder().decode(PersistedState.self, from: off).crowdSharing == false)
    }

    // MARK: The profile goes to the internet at once

    private func storedProfiles(_ h: EngineHarness, client: String, key: GroupKey) -> [String] {
        storedPackets(h, client: client, key: key).compactMap { entry in
            if case .profile(let profile) = entry.packet { return profile.name }
            return nil
        }
    }

    @Test func theProfileIsPublishedAtStart() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        try await a.engine.start()
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).first == "Ana")
    }

    @Test(arguments: [false, true])
    func theProfileIsPublishedOnCreateAndJoinWhileRunning(join: Bool) async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        try await a.engine.start()
        await h.settleAsync()
        let key: GroupKey
        if join {
            let other = h.makeNode("o", displayName: "Other")
            let invite = other.engine.createGroup()
            key = try #require(invite.key)
            try a.engine.join(invite)
        } else {
            key = try #require(a.engine.createGroup().key)
        }
        await h.settleAsync()
        // At once, without waiting for any position cadence.
        #expect(storedProfiles(h, client: "a", key: key).first == "Ana")
    }

    @Test func theProfileIsPublishedWhenTheInternetBecomesReachable() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        let client = try #require(a.internet)
        client.isOffline = true
        try await a.engine.start()
        await h.advanceAsync(5)
        #expect(a.engine.currentInternetStatus()?.reachability == .unreachable)
        #expect(storedProfiles(h, client: "a", key: key).isEmpty)

        client.isOffline = false
        var waited: TimeInterval = 0
        while a.engine.currentInternetStatus()?.reachability != .reachable {
            await h.advanceAsync(0.25)
            waited += 0.25
            try #require(waited < 30)
        }
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).contains("Ana"))
    }

    @Test func aPacketFromAMemberWithNoKnownNamePublishesTheProfileAtMostEvery30Seconds() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        try await a.engine.start()
        await h.settleAsync()
        let atStart = storedProfiles(h, client: "a", key: key).count

        func position(from member: UInt64, source: Source) throws {
            let frame = try sealedFrame(
                .position(PositionPacket(memberID: FriendID(rawValue: member), state: .noFix, battery: nil)),
                key: key, sentAtMillis: h.nowMillis, sender: SessionID(rawValue: member)
            )
            a.engine.ingestForTesting(frame, source: source)
        }
        try position(from: 0x51, source: .bluetooth) // Bluetooth link-ups carry profiles already
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).count == atStart)

        try position(from: 0x52, source: .internet)
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).count == atStart + 1)
        await h.advanceAsync(10)
        try position(from: 0x53, source: .internet)
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).count == atStart + 1)
        await h.advanceAsync(21)
        try position(from: 0x53, source: .bridge)
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).count == atStart + 2)

        // A member whose name is known does not trigger it.
        let named = try sealedFrame(.profile(ProfilePacket(memberID: FriendID(rawValue: 0x54), name: "Dan")), key: key, sentAtMillis: h.nowMillis)
        await h.advanceAsync(31)
        let before = storedProfiles(h, client: "a", key: key).count
        a.engine.ingestForTesting(named, source: .internet)
        await h.settleAsync()
        #expect(storedProfiles(h, client: "a", key: key).count == before)
    }

    // MARK: A stale ping is ignored

    @Test func aPingOlderThan30SecondsIsIgnored() async throws {
        let h = EngineHarness()
        let b = h.makeNode("b", displayName: "Bogdan")
        let key = try #require(b.engine.createGroup().key)
        try await b.engine.start()
        let reader = PingEventReader(b.engine)
        let stranger = FriendID(rawValue: 0x5717)
        let stale = try sealedFrame(
            .ping(PingPacket(from: stranger, to: b.memberID)), key: key, sentAtMillis: h.nowMillis - 31_000
        )
        b.engine.ingestForTesting(stale, source: .internet)
        #expect(b.engine.currentGroupCounters().stalePings == 1)
        #expect(await reader.read().isEmpty)

        let fresh = try sealedFrame(
            .ping(PingPacket(from: stranger, to: b.memberID)), key: key, sentAtMillis: h.nowMillis - 29_000
        )
        b.engine.ingestForTesting(fresh, source: .internet)
        #expect(await reader.read().count == 1)
        #expect(b.engine.currentGroupCounters().stalePings == 1)
    }
}
