import Foundation
import Testing
@testable import FriendFinderKit

@Suite(.timeLimit(.minutes(1))) struct InternetCourierTests {
    private typealias Delivery = CourierRecorder.Delivery
    private let groupA = CourierFixture.groupA
    private let groupB = CourierFixture.groupB

    // MARK: Publish and fetch

    @Test func publishedFrameReachesTheOtherCourierOnceWithInternetSource() async {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 1)
        let publishedAt = world.now

        a.courier.publishOwn(frame)
        await world.settle()
        let stored = world.internet.packets(for: groupA)
        #expect(stored.map(\.packet) == [InternetPacket.encode(frame: frame, bridged: false)])
        #expect(a.counters.published == 1)
        #expect(a.status.lastPublishAt == publishedAt)

        await world.advance(5)
        #expect(b.recorder.deliveries == [Delivery(frame: CourierFixture.fetched(frame), source: .internet, fetchedAt: world.now)])
        #expect(b.counters.fetched == 1)
        #expect(b.status.lastPacketAt == world.now)
        #expect(b.status.lastFetchAt == world.now)
        // The publisher fetches its own frame back and recognises it.
        #expect(a.recorder.deliveries.isEmpty)
        #expect(a.counters.duplicates == 1)

        // Later fetches return the same packet; it is not delivered again.
        await world.advance(10)
        #expect(b.recorder.deliveries.count == 1)
        #expect(b.counters.duplicates == 2)
        #expect(b.client.fetchCallCount == 4)
    }

    @Test func everyGroupFrameTypeIsCarried() async {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)
        let frames = [MeshFrameType.position, .profile, .ping, .meetingPoint, .seek].map {
            CourierFixture.frame($0, sentAt: world.now, seed: 2)
        }
        for frame in frames {
            a.courier.publishOwn(frame)
            await world.settle() // the courier takes only a few publishes at a time
        }
        await world.advance(5)
        #expect(Set(b.recorder.deliveries.map(\.frame.header.type)) == [.position, .profile, .ping, .meetingPoint, .seek])
        #expect(b.recorder.deliveries.allSatisfy { $0.source == .internet && $0.frame.header.ttl == 0 })
        #expect(a.counters.published == 5)
    }

    @Test func aPrecisionFrameIsNeverPublishedBridgedOrFetched() async {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)
        let frame = CourierFixture.frame(.precision, sentAt: world.now, seed: 3)
        #expect(!a.courier.publishOwn(frame))
        a.courier.offerForBridge(frame)
        await world.settle()
        await world.advance(5)
        #expect(world.internet.packets(for: groupA).isEmpty)
        #expect(a.counters.published == 0)
        #expect(b.recorder.deliveries.isEmpty)
        // Put on the internet by somebody else, it is not delivered either.
        try? await world.internet.client("c").publish(InternetPacket.encode(frame: frame, bridged: false), group: groupA)
        await world.advance(10)
        #expect(b.recorder.deliveries.isEmpty)
    }

    @Test func onlyPrecisionAndNonGroupFramesStayOffTheInternet() {
        for type in MeshFrameType.allCases {
            #expect(type.travelsOverInternet == (type.isGroupFrame && type != .precision))
        }
        #expect(!MeshFrameType.precision.travelsOverInternet)
        #expect(MeshFrameType.position.travelsOverInternet)
        #expect(MeshFrameType.meetingPoint.travelsOverInternet)
        #expect(MeshFrameType.seek.travelsOverInternet)
        #expect(!MeshFrameType.announcement.travelsOverInternet)
        #expect(!MeshFrameType.hello.travelsOverInternet)
    }

    @Test func frameOfAnotherGroupIsNotDelivered() async throws {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)

        // Published under its own tag: never fetched by a member of group A.
        a.courier.publishOwn(CourierFixture.frame(.position, group: groupB, sentAt: world.now, seed: 1))
        await world.settle()
        #expect(world.internet.packets(for: groupB).count == 1)

        // Stored under A's tag by a misbehaving client: fetched, then dropped.
        let foreign = CourierFixture.frame(.profile, group: groupB, sender: CourierFixture.senderB, sentAt: world.now, seed: 2)
        try await world.internet.client("rogue").publish(InternetPacket.encode(frame: foreign, bridged: false), group: groupA)

        await world.advance(5)
        #expect(b.recorder.deliveries.isEmpty)
        #expect(b.counters.dropped == 1)
        #expect(b.client.fetchCalls.allSatisfy { $0.group == groupA })
    }

    @Test func malformedHelloAndStalePacketsAreDropped() async throws {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        let rogue = world.internet.client("rogue")
        let hello = CourierFixture.frame(.hello, sentAt: world.now)
        let stale = CourierFixture.frame(.position, sentAt: world.now - 700, seed: 3)
        let good = CourierFixture.frame(.position, sentAt: world.now, seed: 4)

        try await rogue.publish(Data([0x00, 0x01, 0x02]), group: groupA)
        try await rogue.publish(Data(), group: groupA)
        try await rogue.publish(Data([0]) + hello.encoded(), group: groupA)
        try await rogue.publish(InternetPacket.encode(frame: stale, bridged: false), group: groupA)
        try await rogue.publish(InternetPacket.encode(frame: good, bridged: false), group: groupA)

        await world.advance(5)
        #expect(b.recorder.deliveries.map(\.frame) == [CourierFixture.fetched(good)])
        #expect(b.counters.dropped == 4)
        #expect(b.counters.fetched == 1)
    }

    @Test func duplicatesInOneResponseAreDeliveredOnce() async {
        let world = CourierWorld()
        world.internet.returnsDuplicates = true
        let a = await world.node("a")
        let b = await world.node("b", group: groupA)
        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 1))
        a.courier.publishOwn(CourierFixture.frame(.profile, sentAt: world.now, seed: 1))
        await world.settle()

        await world.advance(5)
        #expect(b.recorder.deliveries.count == 2)
        #expect(b.counters.duplicates == 2)
    }

    @Test func fetchFollowsTheConfiguredInterval() async {
        var config = InternetCourierConfig.standard
        config.fetchInterval = 7
        let world = CourierWorld()
        let start = world.now
        let b = await world.node("b", group: groupA, config: config)
        await world.advance(21)
        #expect(b.client.fetchCalls.map { $0.calledAt.timeIntervalSince(start) } == [0, 7, 14, 21])
    }

    @Test func standardConfigTakesThePublicFetchInterval() {
        #expect(InternetCourierConfig.standard.fetchInterval == FriendFinderConfiguration().internetFetchInterval)
        var public_ = FriendFinderConfiguration()
        public_.internetFetchInterval = 11
        #expect(InternetCourierConfig(public_).fetchInterval == 11)
        let standard = InternetCourierConfig.standard
        #expect(standard.fetchLookback == 600)
        #expect(standard.fetchOverlap == 5)
        #expect(standard.dedupCapacity == 4096)
        #expect(standard.dedupTTL == 600)
        #expect(standard.unreachableAfterFailures == 3)
        #expect(standard.unreachableAfterSilence == 60)
        #expect(standard.unreachableRetryInterval == 10)
        #expect(standard.maxOwnPublishesInFlight == 4)
        #expect(standard.bridgePositionMinInterval == 10)
        #expect(standard.bridgeRatePerSecond == 5)
        #expect(standard.bridgeBurst == 20)
        #expect(standard.bridgeRatePerGroupPerSecond == 2)
        #expect(standard.bridgeBurstPerGroup == 6)
    }

    // MARK: since

    @Test func sinceStartsTenMinutesBackThenFollowsTheNewestFrame() async throws {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        #expect(b.client.fetchCalls.map(\.since) == [world.now - 600])

        await world.advance(5)
        #expect(b.client.fetchCalls.last?.since == world.now - 600)

        let sentAt = world.now - 2
        let frame = CourierFixture.frame(.position, sentAt: sentAt, seed: 1)
        try await world.internet.client("a").publish(InternetPacket.encode(frame: frame, bridged: false), group: groupA)
        await world.advance(5)
        #expect(b.recorder.deliveries.count == 1)

        await world.advance(5)
        #expect(b.client.fetchCalls.last?.since == sentAt - 5)

        // An older frame does not move since back.
        let older = CourierFixture.frame(.profile, sentAt: sentAt - 30, seed: 2)
        try await world.internet.client("a").publish(InternetPacket.encode(frame: older, bridged: false), group: groupA)
        await world.advance(5)
        #expect(b.recorder.deliveries.count == 2)
        await world.advance(5)
        #expect(b.client.fetchCalls.last?.since == sentAt - 5)
    }

    @Test func sinceNeverGoesIntoTheFuture() async throws {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        let rogue = world.internet.client("rogue")

        // A frame claiming to come from an hour ahead does not move since at all.
        let future = CourierFixture.frame(.position, sentAt: world.now + 3600, seed: 1)
        try await rogue.publish(InternetPacket.encode(frame: future, bridged: false), group: groupA)
        await world.advance(5)
        await world.advance(5)
        var last = try #require(b.client.fetchCalls.last)
        #expect(last.since == last.calledAt - 600)

        // A frame at the current time, then the clock steps back an hour.
        let current = CourierFixture.frame(.profile, sentAt: world.now, seed: 2)
        try await rogue.publish(InternetPacket.encode(frame: current, bridged: false), group: groupA)
        await world.advance(5)
        world.clock.advance(by: -3600)
        await world.advance(5)
        last = try #require(b.client.fetchCalls.last)
        #expect(last.since == last.calledAt - 5)
        #expect(last.since < world.now)
        await world.advance(5)
        last = try #require(b.client.fetchCalls.last)
        #expect(last.since <= last.calledAt - 5)
        #expect(last.since >= last.calledAt - 600)
    }

    // MARK: Reachability

    @Test func threeFailuresFlipReachabilityOnceAndOneSuccessFlipsItBack() async {
        let world = CourierWorld()
        let b = await world.node("b")
        b.client.isOffline = true
        b.courier.setGroup(groupA)
        await world.settle()
        #expect(b.status.reachability == .unknown)
        await world.advance(5)
        #expect(b.recorder.statuses.isEmpty)
        await world.advance(5)
        #expect(b.recorder.statuses.map(\.reachability) == [.unreachable])
        #expect(!b.status.reachable)

        await world.advance(15)
        #expect(b.recorder.statuses.count == 1)
        #expect(b.counters.failures == 6)
        #expect(b.status.lastError == "fetch failed (TransportError)")
        #expect(b.status.lastFetchAt == nil)

        b.client.isOffline = false
        await world.advance(5)
        #expect(b.recorder.statuses.map(\.reachability) == [.unreachable, .reachable])
        #expect(b.status.reachable)
        #expect(b.status.lastFetchAt == world.now)
        await world.advance(10)
        #expect(b.recorder.statuses.count == 2)
    }

    @Test func firstSuccessReportsReachableOnce() async {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        await world.advance(10)
        #expect(b.recorder.statuses.map(\.reachability) == [.reachable])
        #expect(b.status.lastError == nil)
    }

    @Test func whileUnreachableAtMostOnePublishAttemptPerTenSeconds() async {
        let world = CourierWorld()
        let a = await world.node("a")
        a.client.isOffline = true
        var seed: UInt8 = 0
        func publish(_ count: Int) async {
            for _ in 0..<count {
                seed &+= 1
                a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
                await a.courier.waitUntilIdle()
            }
        }

        await publish(3)
        #expect(a.client.publishCallCount == 3)
        #expect(a.recorder.statuses.map(\.reachability) == [.unreachable])
        #expect(a.status.lastError == "publish failed (TransportError)")

        await publish(5)
        #expect(a.client.publishCallCount == 3)
        #expect(a.counters.dropped == 5)

        await world.advance(9)
        await publish(3)
        #expect(a.client.publishCallCount == 3)

        await world.advance(1)
        await publish(3)
        #expect(a.client.publishCallCount == 4)
        #expect(a.counters.dropped == 10)

        await world.advance(5)
        await publish(1)
        #expect(a.client.publishCallCount == 4)

        await world.advance(5)
        a.client.isOffline = false
        await publish(1)
        #expect(a.client.publishCallCount == 5)
        #expect(a.recorder.statuses.map(\.reachability) == [.unreachable, .reachable])
        await publish(3)
        #expect(a.client.publishCallCount == 8)
        #expect(a.counters.published == 4)
        #expect(a.counters.failures == 4)
        #expect(a.counters.dropped == 11)
    }

    @Test func noSuccessForSixtySecondsWhileBusyMeansUnreachable() async {
        var config = InternetCourierConfig.standard
        config.requestTimeout = 1000
        let world = CourierWorld()
        let a = await world.node("a", config: config)
        a.client.latency = 500
        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 1))
        await world.internet.waitUntilParked(1)
        for _ in 0..<59 { world.tick() }
        #expect(a.status.reachability == .unknown)
        world.tick()
        #expect(a.recorder.statuses.map(\.reachability) == [.unreachable])
        #expect(a.counters.failures == 0)
        a.courier.stop()
        await a.courier.waitUntilIdle()
    }

    @Test func callThatHangsTimesOutAsAFailure() async {
        let world = CourierWorld()
        let b = await world.node("b")
        b.client.latency = 20
        b.courier.setGroup(groupA)
        await world.internet.waitUntilParked(1)
        for _ in 0..<14 { world.tick() }
        #expect(b.counters.failures == 0)
        #expect(b.client.fetchCallCount == 1)
        world.tick()
        #expect(b.counters.failures == 1)
        #expect(b.status.lastError == "fetch timed out")
        // The next tick started a fresh fetch.
        await world.internet.waitForParkedCalls(total: 2)
        #expect(b.client.fetchCallCount == 2)
        b.courier.stop()
        await b.courier.waitUntilIdle()
    }

    // MARK: Offline and limits

    @Test func offlineClientNeverBlocksAndCountsTheDrops() async {
        let world = CourierWorld()
        let a = await world.node("a")
        a.client.isOffline = true
        for seed in UInt8(1)...3 {
            a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
            await a.courier.waitUntilIdle()
        }
        for seed in UInt8(10)..<30 {
            a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
            a.courier.offerForBridge(CourierFixture.frame(.profile, group: groupB, sender: CourierFixture.senderB, sentAt: world.now, seed: seed))
        }
        await a.courier.waitUntilIdle()
        let counters = a.counters
        #expect(counters.published == 0)
        #expect(counters.bridged == 0)
        #expect(counters.failures == 3)
        #expect(counters.dropped == 40)
        #expect(a.client.publishCallCount == 3)
        #expect(!a.status.reachable)
    }

    @Test func atMostFourOwnPublishesInFlight() async {
        let world = CourierWorld()
        let a = await world.node("a")
        a.client.latency = 1
        for seed in UInt8(1)...10 {
            a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
        }
        await world.internet.waitUntilParked(4)
        #expect(a.counters.dropped == 6)
        #expect(a.client.publishCallCount == 4)
        world.tick()
        await world.settle()
        #expect(a.counters.published == 4)
        #expect(world.internet.allPackets.count == 4)

        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 11))
        await world.internet.waitUntilParked(1)
        world.tick()
        await world.settle()
        #expect(a.counters.published == 5)
    }

    @Test func publishOwnPublishesWhateverItIsGivenButNeverHello() async {
        let world = CourierWorld()
        let a = await world.node("a")
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 1)
        a.courier.publishOwn(frame)
        a.courier.publishOwn(frame)
        a.courier.publishOwn(CourierFixture.frame(.hello, sentAt: world.now))
        await world.settle()
        #expect(a.client.publishCallCount == 2)
        #expect(a.counters.published == 2)
        #expect(a.counters.dropped == 1)
    }

    // MARK: Lifecycle

    @Test func stopCancelsPollingAndStartResumes() async {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)
        let first = CourierFixture.frame(.position, sentAt: world.now, seed: 1)
        a.courier.publishOwn(first)
        await world.settle()
        await world.advance(5)
        #expect(b.recorder.deliveries.count == 1)

        b.courier.stop()
        let callsAtStop = b.client.fetchCallCount
        let second = CourierFixture.frame(.profile, sentAt: world.now, seed: 2)
        a.courier.publishOwn(second)
        await world.settle()
        await world.advance(30)
        #expect(b.client.fetchCallCount == callsAtStop)
        #expect(b.recorder.deliveries.count == 1)

        // Stopped: nothing is uploaded either.
        b.courier.publishOwn(CourierFixture.frame(.position, sender: CourierFixture.senderB, sentAt: world.now, seed: 3))
        await world.settle()
        #expect(b.client.publishCallCount == 0)

        b.courier.start()
        await world.settle()
        #expect(b.client.fetchCallCount == callsAtStop + 1)
        #expect(b.recorder.deliveries.map(\.frame) == [CourierFixture.fetched(first), CourierFixture.fetched(second)])
        await world.advance(5)
        #expect(b.client.fetchCallCount == callsAtStop + 2)
    }

    @Test func nothingIsDeliveredAfterStopEvenFromAFetchInFlight() async {
        let world = CourierWorld()
        let a = await world.node("a")
        let b = await world.node("b")
        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 1))
        await world.settle()

        b.client.latency = 2
        b.courier.setGroup(groupA)
        await world.internet.waitUntilParked(1)
        b.courier.stop()
        for _ in 0..<5 { world.tick() }
        await world.settle()
        #expect(b.recorder.deliveries.isEmpty)
        #expect(b.counters.failures == 0)

        b.client.latency = 0
        b.courier.start()
        await world.settle()
        #expect(b.recorder.deliveries.count == 1)
    }

    @Test func setGroupNilStopsFetching() async {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        await world.advance(5)
        b.courier.setGroup(nil)
        let calls = b.client.fetchCallCount
        await world.advance(30)
        #expect(b.client.fetchCallCount == calls)
    }

    @Test func changingGroupClearsDedupAndSince() async {
        let world = CourierWorld()
        let a = await world.node("a")
        let b = await world.node("b", group: groupA)
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 1)
        a.courier.publishOwn(frame)
        await world.settle()
        await world.advance(5)
        await world.advance(5)
        #expect(b.recorder.deliveries.count == 1)
        #expect(b.client.fetchCalls.last?.since == frame.header.sentAt - 5)

        b.courier.setGroup(groupB)
        await world.settle()
        #expect(b.client.fetchCalls.last == .init(group: groupB, since: world.now - 600, calledAt: world.now))

        b.courier.setGroup(groupA)
        await world.settle()
        #expect(b.client.fetchCalls.last == .init(group: groupA, since: world.now - 600, calledAt: world.now))
        #expect(b.recorder.deliveries.count == 2)
    }

    @Test func slowFetchNeverOverlapsTheNext() async {
        let world = CourierWorld()
        let b = await world.node("b")
        b.client.latency = 12
        b.courier.setGroup(groupA)
        await world.internet.waitUntilParked(1)
        for _ in 0..<11 { world.tick() }
        #expect(b.client.fetchCallCount == 1)
        world.tick()
        await world.settle()
        #expect(b.status.lastFetchAt == world.now)
        for _ in 0..<3 { world.tick() }
        await world.internet.waitForParkedCalls(total: 2)
        #expect(b.client.fetchCallCount == 2)
        for _ in 0..<11 { world.tick() }
        #expect(b.client.fetchCallCount == 2)
        world.tick()
        await world.settle()
        #expect(b.client.maxConcurrentFetches == 1)
        #expect(b.counters.failures == 0)
        b.courier.stop()
    }

    // MARK: Privacy

    @Test func noPacketBytesOrGroupTagInAnyLogLineOrError() async throws {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let b = await world.node("b", group: groupA)
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 9)
        let foreign = CourierFixture.frame(.profile, group: groupB, sender: CourierFixture.senderB, sentAt: world.now, seed: 9)

        a.courier.publishOwn(frame)
        a.courier.offerForBridge(foreign)
        try await world.internet.client("rogue").publish(Data([0xde, 0xad, 0xbe, 0xef]), group: groupA)
        await world.settle()
        await world.advance(5)
        b.client.isOffline = true
        a.client.isOffline = true
        a.courier.publishOwn(CourierFixture.frame(.ping, sentAt: world.now, seed: 9))
        await world.advance(15)
        b.courier.setGroup(groupB)
        b.courier.setGroup(nil)
        b.courier.stop()
        a.courier.stop()
        let c = await world.node("c")
        c.client.latency = 30
        c.courier.publishOwn(CourierFixture.frame(.profile, sentAt: world.now, seed: 10))
        await world.internet.waitUntilParked(1)
        for _ in 0..<15 { world.tick() }
        await world.settle()
        c.courier.stop()

        let forbidden = [
            groupA.hexString, groupB.hexString, String(groupA.rawValue), String(groupB.rawValue),
            CourierFixture.senderA.description, CourierFixture.senderB.description,
            frame.payload.hex, frame.payload.prefix(12).hex, frame.payload.suffix(16).hex,
            foreign.payload.suffix(16).hex, InternetPacket.encode(frame: frame, bridged: false).prefix(12).hex,
            "deadbeef",
        ]
        let lines = a.courier.recentLog() + b.courier.recentLog() + c.courier.recentLog()
            + [a.status.lastError, b.status.lastError, c.status.lastError].compactMap { $0 }
        #expect(lines.count > 6)
        #expect(c.status.lastError == "publish timed out")
        #expect(b.status.lastError == "fetch failed (TransportError)")
        for line in lines {
            for secret in forbidden {
                #expect(!line.lowercased().contains(secret), "leak in: \(line)")
            }
        }
    }
}
