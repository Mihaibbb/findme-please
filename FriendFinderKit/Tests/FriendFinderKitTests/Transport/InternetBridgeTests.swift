import Foundation
import Testing
@testable import FriendFinderKit

@Suite(.timeLimit(.minutes(1))) struct InternetBridgeTests {
    private typealias Delivery = CourierRecorder.Delivery
    private let groupA = CourierFixture.groupA
    private let groupB = CourierFixture.groupB

    private func sender(_ index: Int) -> SessionID {
        SessionID(rawValue: 0x5000_0000_0000_0000 | UInt64(index))
    }

    @Test func bridgedFrameIsFetchedWithBridgeSource() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        let c = await world.node("c", group: groupA)
        let heard = CourierFixture.frame(.position, sentAt: world.now, seed: 1, ttl: 5)

        bridge.courier.offerForBridge(heard)
        await world.settle()
        #expect(world.internet.packets(for: groupA).map(\.packet) == [InternetPacket.encode(frame: heard, bridged: true)])
        #expect(bridge.counters.bridged == 1)
        #expect(bridge.counters.published == 0)
        #expect(bridge.status.lastPublishAt == world.now)

        await world.advance(5)
        #expect(c.recorder.deliveries == [Delivery(frame: CourierFixture.fetched(heard), source: .bridge, fetchedAt: world.now)])
    }

    @Test func aMemberOfAnotherGroupBridgesToo() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge", group: groupB)
        let c = await world.node("c", group: groupA)
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 1))
        await world.settle()
        await world.advance(5)
        #expect(c.recorder.deliveries.map(\.source) == [.bridge])
        #expect(bridge.recorder.deliveries.isEmpty)
    }

    @Test func sameFrameOfferedTwiceIsUploadedOnce() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        let heard = CourierFixture.frame(.position, sentAt: world.now, seed: 1, ttl: 6)
        var relayedCopy = heard
        relayedCopy.header.ttl = 4

        bridge.courier.offerForBridge(heard)
        bridge.courier.offerForBridge(heard)
        bridge.courier.offerForBridge(relayedCopy)
        await world.settle()
        await world.advance(30)
        bridge.courier.offerForBridge(heard)
        await world.settle()
        #expect(bridge.client.publishCallCount == 1)
        #expect(bridge.counters.duplicates == 3)
        #expect(bridge.counters.bridged == 1)
    }

    @Test func twoBridgesUploadTwiceButTheReceiverDeliversOnce() async {
        let world = CourierWorld()
        let first = await world.node("bridge1")
        let second = await world.node("bridge2")
        let c = await world.node("c", group: groupA)
        let heard = CourierFixture.frame(.profile, sentAt: world.now, seed: 1)

        first.courier.offerForBridge(heard)
        second.courier.offerForBridge(heard)
        await world.settle()
        #expect(world.internet.packets(for: groupA).map(\.client).sorted() == ["bridge1", "bridge2"])

        await world.advance(5)
        #expect(c.recorder.deliveries.count == 1)
        #expect(c.recorder.deliveries.first?.source == .bridge)
        #expect(c.counters.duplicates == 1)
    }

    @Test func bridgeAndOriginatorUploadsAreDeliveredOnce() async {
        let world = CourierWorld()
        let origin = await world.node("origin")
        let bridge = await world.node("bridge")
        let c = await world.node("c", group: groupA)
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 1)

        origin.courier.publishOwn(frame)
        await world.settle()
        bridge.courier.offerForBridge(frame)
        await world.settle()
        await world.advance(5)
        #expect(c.recorder.deliveries.map(\.source) == [.internet])
        #expect(c.counters.duplicates == 1)
    }

    @Test func onePositionPerSenderEveryTenSeconds() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        func offerPosition(from sender: SessionID, seed: UInt8) async {
            bridge.courier.offerForBridge(CourierFixture.frame(.position, sender: sender, sentAt: world.now, seed: seed))
            await world.settle()
        }

        await offerPosition(from: CourierFixture.senderA, seed: 1)
        await world.advance(3)
        await offerPosition(from: CourierFixture.senderA, seed: 2)
        await world.advance(6)
        await offerPosition(from: CourierFixture.senderA, seed: 3)
        #expect(bridge.client.publishCallCount == 1)
        #expect(bridge.counters.dropped == 2)

        // Another sender is not held back.
        await offerPosition(from: CourierFixture.senderB, seed: 4)
        #expect(bridge.client.publishCallCount == 2)

        await world.advance(1)
        await offerPosition(from: CourierFixture.senderA, seed: 5)
        #expect(bridge.client.publishCallCount == 3)
        await offerPosition(from: CourierFixture.senderA, seed: 6)
        #expect(bridge.client.publishCallCount == 3)
    }

    @Test func profileAndPingInTheSameInstantBothUpload() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        bridge.courier.offerForBridge(CourierFixture.frame(.position, sentAt: world.now, seed: 1))
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 1))
        bridge.courier.offerForBridge(CourierFixture.frame(.ping, sentAt: world.now, seed: 1))
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 2))
        bridge.courier.offerForBridge(CourierFixture.frame(.ping, sentAt: world.now, seed: 2))
        bridge.courier.offerForBridge(CourierFixture.frame(.position, sentAt: world.now, seed: 2))
        await world.settle()
        let types = world.internet.packets(for: groupA).map { $0.packet[$0.packet.startIndex + 2] }
        // Uploads run concurrently, so the stored order is not fixed.
        #expect(types.sorted() == [0x10, 0x11, 0x11, 0x12, 0x12])
        #expect(bridge.counters.bridged == 5)
        #expect(bridge.counters.dropped == 1)
    }

    @Test func perGroupBudgetHoldsUnderAFloodAndRefills() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        func flood(_ round: Int) async {
            for index in 0..<200 {
                bridge.courier.offerForBridge(CourierFixture.frame(.profile, sender: sender(round * 1000 + index), sentAt: world.now))
            }
            await world.settle()
        }

        await flood(0)
        #expect(bridge.client.publishCallCount == 6)
        #expect(bridge.counters.dropped == 194)

        await world.advance(1)
        await flood(1)
        #expect(bridge.client.publishCallCount == 8)

        // Another group has its own bucket.
        for index in 0..<10 {
            bridge.courier.offerForBridge(CourierFixture.frame(.ping, group: groupB, sender: sender(5000 + index), sentAt: world.now))
        }
        await world.settle()
        #expect(world.internet.packets(for: groupB).count == 6)

        await world.advance(10)
        await flood(2)
        #expect(world.internet.packets(for: groupA).count == 14)
        #expect(bridge.counters.bridged == 20)
    }

    @Test func globalBudgetHoldsUnderAFloodAndRefills() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        var nextGroup: UInt64 = 1
        func flood(_ count: Int) async {
            for _ in 0..<count {
                let group = GroupTag(rawValue: 0x7700_0000_0000_0000 | nextGroup)
                bridge.courier.offerForBridge(CourierFixture.frame(.ping, group: group, sender: sender(Int(nextGroup)), sentAt: world.now))
                nextGroup += 1
            }
            await world.settle()
        }

        await flood(200)
        #expect(bridge.client.publishCallCount == 20)
        #expect(bridge.counters.dropped == 180)

        await world.advance(1)
        await flood(200)
        #expect(bridge.client.publishCallCount == 25)

        await world.advance(2)
        await flood(200)
        #expect(bridge.client.publishCallCount == 35)

        await world.advance(60)
        await flood(200)
        #expect(bridge.client.publishCallCount == 55)
        #expect(bridge.counters.bridged == 55)
        #expect(bridge.counters.dropped == 800 - 55)
    }

    @Test func helloIsNeverUploaded() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge", group: groupA)
        for seed in UInt8(1)...5 {
            bridge.courier.offerForBridge(CourierFixture.frame(.hello, sender: sender(Int(seed)), sentAt: world.now))
        }
        bridge.courier.publishOwn(CourierFixture.frame(.hello, sentAt: world.now))
        await world.settle()
        await world.advance(5)
        #expect(bridge.client.publishCallCount == 0)
        #expect(world.internet.allPackets.isEmpty)
        #expect(bridge.counters.bridged == 0)
    }

    @Test func aFrameWithoutATagIsNotBridged() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge")
        let short = MeshFrame(
            header: MeshFrameHeader(type: .profile, ttl: 5, sentAtMillis: 1, payloadLength: 4, senderID: CourierFixture.senderA),
            payload: Data([1, 2, 3, 4])
        )
        bridge.courier.offerForBridge(short)
        await world.settle()
        #expect(bridge.client.publishCallCount == 0)
        #expect(bridge.counters.dropped == 1)
    }

    @Test func nothingIsBridgedWhileStopped() async {
        let world = CourierWorld()
        let bridge = await world.node("bridge", start: false)
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 1))
        await world.settle()
        #expect(bridge.client.publishCallCount == 0)
        #expect(bridge.counters.dropped == 1)

        bridge.courier.start()
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 2))
        await world.settle()
        #expect(bridge.client.publishCallCount == 1)

        bridge.courier.stop()
        bridge.courier.offerForBridge(CourierFixture.frame(.profile, sentAt: world.now, seed: 3))
        await world.settle()
        #expect(bridge.client.publishCallCount == 1)
    }

    @Test func aFetchedFrameIsNeverOfferedBack() async throws {
        let world = CourierWorld()
        let origin = await world.node("origin")
        let c = await world.node("c", group: groupA)
        let frame = CourierFixture.frame(.position, sentAt: world.now, seed: 1)
        origin.courier.publishOwn(frame)
        await world.settle()
        await world.advance(5)
        let delivered = try #require(c.recorder.deliveries.first?.frame)
        #expect(delivered == CourierFixture.fetched(frame))

        // As delivered, and as if it came back over Bluetooth with a ttl.
        c.courier.offerForBridge(delivered)
        c.courier.offerForBridge(frame)
        await world.settle()
        #expect(c.client.publishCallCount == 0)
        #expect(c.counters.duplicates == 2)
        #expect(world.internet.allPackets.count == 1)
    }

    @Test func ownFrameIsNotBridgedAgain() async {
        let world = CourierWorld()
        let a = await world.node("a", group: groupA)
        let frame = CourierFixture.frame(.profile, sentAt: world.now, seed: 1)
        a.courier.publishOwn(frame)
        a.courier.offerForBridge(frame)
        await world.settle()
        #expect(a.client.publishCallCount == 1)
        #expect(a.counters.published == 1)
        #expect(a.counters.bridged == 0)
    }

    // MARK: BridgePolicy

    @Test func policyTablesStayBounded() {
        var config = InternetCourierConfig.standard
        config.bridgeRatePerSecond = 1_000_000
        config.bridgeBurst = 1_000_000
        config.bridgeRatePerGroupPerSecond = 1_000_000
        config.bridgeBurstPerGroup = 1_000_000
        var policy = BridgePolicy(config: config)
        let now = Date(timeIntervalSince1970: 1_797_076_800)
        for index in 0..<3000 {
            let group = GroupTag(rawValue: UInt64(index))
            let frame = CourierFixture.frame(.position, group: group, sender: sender(index), sentAt: now)
            #expect(policy.admit(frame, tag: group, now: now) == .allow)
        }
        #expect(policy.trackedSenderCount == config.maxBridgeSendersTracked)
        #expect(policy.trackedGroupCount == config.maxBridgeGroupsTracked)
    }

    @Test func policyRefusalsSpendNothing() {
        var policy = BridgePolicy(config: .standard)
        let now = Date(timeIntervalSince1970: 1_797_076_800)
        let tag = CourierFixture.groupA
        #expect(policy.admit(CourierFixture.frame(.position, sentAt: now, seed: 1), tag: tag, now: now) == .allow)
        // Ten refused positions from the same sender leave the group budget alone.
        for seed in UInt8(2)...11 {
            #expect(policy.admit(CourierFixture.frame(.position, sentAt: now, seed: seed), tag: tag, now: now) == .senderTooSoon)
        }
        for index in 0..<5 {
            #expect(policy.admit(CourierFixture.frame(.profile, sender: sender(index), sentAt: now), tag: tag, now: now) == .allow)
        }
        #expect(policy.admit(CourierFixture.frame(.profile, sender: sender(9), sentAt: now), tag: tag, now: now) == .overBudget)
        #expect(policy.admit(CourierFixture.frame(.ping, group: CourierFixture.groupB, sentAt: now), tag: CourierFixture.groupB, now: now) == .allow)
    }

    @Test func policyLetsAPositionThroughWhenTheClockStepsBack() {
        var policy = BridgePolicy(config: .standard)
        let now = Date(timeIntervalSince1970: 1_797_076_800)
        #expect(policy.admit(CourierFixture.frame(.position, sentAt: now, seed: 1), tag: groupA, now: now) == .allow)
        #expect(policy.admit(CourierFixture.frame(.position, sentAt: now, seed: 2), tag: groupA, now: now + 9) == .senderTooSoon)
        #expect(policy.admit(CourierFixture.frame(.position, sentAt: now, seed: 3), tag: groupA, now: now - 60) == .allow)
    }
}
