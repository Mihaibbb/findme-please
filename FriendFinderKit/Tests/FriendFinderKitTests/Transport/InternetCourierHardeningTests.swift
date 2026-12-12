import Foundation
import Testing
@testable import FriendFinderKit

/// An `InternetTransport` whose calls wait until the test releases them and ignore Task
/// cancellation, like a client waiting on its own continuation.
final class StubbornTransport: InternetTransport, @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.
    private let lock = NSLock()
    private var parked: [CheckedContinuation<Void, Never>] = []
    private var parkedTotal = 0
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var activeFetches = 0
    private var maxFetches = 0
    private var fetches = 0
    private var publishes = 0

    func publish(_ packet: Data, group: GroupTag) async throws {
        locked { publishes += 1 }
        await park()
    }

    func fetch(group: GroupTag, since: Date) async throws -> [Data] {
        locked {
            fetches += 1
            activeFetches += 1
            maxFetches = max(maxFetches, activeFetches)
        }
        await park()
        locked { activeFetches -= 1 }
        return []
    }

    var fetchCallCount: Int { locked { fetches } }
    var publishCallCount: Int { locked { publishes } }
    var maxConcurrentFetches: Int { locked { maxFetches } }

    /// Returns once at least `total` calls have parked since creation.
    func waitForParkedCalls(total: Int) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if parkedTotal >= total {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append((total, continuation))
                lock.unlock()
            }
        }
    }

    /// Lets every parked call return.
    func releaseAll() {
        let released: [CheckedContinuation<Void, Never>] = locked {
            defer { parked.removeAll() }
            return parked
        }
        for continuation in released { continuation.resume() }
    }

    private func park() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            parked.append(continuation)
            parkedTotal += 1
            let total = parkedTotal
            let ready = waiters.filter { $0.count <= total }
            waiters.removeAll { $0.count <= total }
            lock.unlock()
            for waiter in ready { waiter.continuation.resume() }
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

@Suite(.timeLimit(.minutes(1))) struct InternetCourierHardeningTests {
    private let groupA = CourierFixture.groupA
    private let groupB = CourierFixture.groupB

    private func stubbornCourier(_ world: CourierWorld) -> (InternetCourier, StubbornTransport) {
        let transport = StubbornTransport()
        let courier = InternetCourier(transport: transport, clock: world.clock, scheduler: world.scheduler)
        return (courier, transport)
    }

    /// Moves the world's clock and scheduler one second, then waits for the courier's queue.
    private func tick(_ world: CourierWorld, _ courier: InternetCourier, _ count: Int = 1) {
        for _ in 0..<count {
            world.clock.advance(by: 1)
            world.scheduler.runDue(advancing: 1)
            _ = courier.status()
        }
    }

    // MARK: since

    @Test func aFutureFrameThenAFailedFetchStillCoversTheGap() async throws {
        let world = CourierWorld()
        let b = await world.node("b", group: groupA)
        let rogue = world.internet.client("rogue")
        let future = CourierFixture.frame(.position, sender: CourierFixture.senderB, sentAt: world.now + 3600, seed: 1)
        try await rogue.publish(InternetPacket.encode(frame: future, bridged: false), group: groupA)
        await world.advance(5)
        #expect(b.recorder.deliveries.count == 1)

        // A real frame is stored, then one fetch fails.
        b.client.isOffline = true
        let real = CourierFixture.frame(.position, sentAt: world.now, seed: 2)
        try await world.internet.client("a").publish(InternetPacket.encode(frame: real, bridged: false), group: groupA)
        await world.advance(5)
        #expect(b.counters.failures == 1)
        b.client.isOffline = false
        await world.advance(5)
        #expect(b.recorder.deliveries.map(\.frame).contains(CourierFixture.fetched(real)))
    }

    // MARK: Unreachable retry slots

    @Test func bridgeOffersWhileUnreachableLeaveTheOwnPublishItsAttempt() async {
        let world = CourierWorld()
        let a = await world.node("a")
        a.client.isOffline = true
        for seed in UInt8(1)...3 {
            a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
            await a.courier.waitUntilIdle()
        }
        #expect(a.status.reachability == .unreachable)
        #expect(a.client.publishCallCount == 3)

        await world.advance(10)
        // A crowd's offer comes first and takes the bridge attempt...
        a.courier.offerForBridge(CourierFixture.frame(.profile, group: groupB, sender: CourierFixture.senderB, sentAt: world.now, seed: 9))
        a.courier.offerForBridge(CourierFixture.frame(.ping, group: groupB, sender: CourierFixture.senderB, sentAt: world.now, seed: 9))
        await a.courier.waitUntilIdle()
        #expect(a.client.publishCallCount == 4)
        // ...and the own position still gets its own attempt.
        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 10))
        await a.courier.waitUntilIdle()
        #expect(a.client.publishCallCount == 5)
        a.courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 11))
        await a.courier.waitUntilIdle()
        #expect(a.client.publishCallCount == 5)
    }

    // MARK: Cancelled calls keep their slot

    @Test func aTimedOutFetchThatIgnoresCancellationIsNeverOverlapped() async {
        let world = CourierWorld()
        let (courier, transport) = stubbornCourier(world)
        courier.start()
        courier.setGroup(groupA)
        await transport.waitForParkedCalls(total: 1)

        tick(world, courier, 15)
        #expect(courier.status().lastError == "fetch timed out")
        #expect(courier.callCounts().running == 0)
        #expect(courier.callCounts().draining == 1)
        tick(world, courier, 20)
        #expect(courier.callCounts().running == 0)
        #expect(transport.fetchCallCount == 1)

        // The old call finally returns: the next fetch starts at once, alone.
        transport.releaseAll()
        await transport.waitForParkedCalls(total: 2)
        #expect(courier.callCounts().draining == 0)
        #expect(courier.callCounts().running == 1)
        #expect(transport.fetchCallCount == 2)
        #expect(transport.maxConcurrentFetches == 1)

        courier.stop()
        transport.releaseAll()
        await courier.waitUntilIdle()
    }

    @Test func aGroupChangeWaitsForTheCancelledFetchToReturn() async {
        let world = CourierWorld()
        let (courier, transport) = stubbornCourier(world)
        courier.start()
        courier.setGroup(groupA)
        await transport.waitForParkedCalls(total: 1)

        courier.setGroup(groupB)
        tick(world, courier, 10)
        #expect(courier.callCounts().running == 0)
        #expect(courier.callCounts().draining == 1)

        transport.releaseAll()
        await transport.waitForParkedCalls(total: 2)
        #expect(transport.maxConcurrentFetches == 1)
        courier.stop()
        transport.releaseAll()
        await courier.waitUntilIdle()
    }

    @Test func uploadsCancelledByStopKeepTheirSlotsUntilTheyReturn() async {
        let world = CourierWorld()
        let (courier, transport) = stubbornCourier(world)
        courier.start()
        for seed in UInt8(1)...4 {
            courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: seed))
        }
        await transport.waitForParkedCalls(total: 4)

        courier.stop()
        courier.start()
        courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 5))
        #expect(courier.status().counters.dropped == 1)
        #expect(courier.callCounts().draining == 4)

        transport.releaseAll()
        await courier.waitUntilIdle()
        courier.publishOwn(CourierFixture.frame(.position, sentAt: world.now, seed: 6))
        await transport.waitForParkedCalls(total: 5)
        #expect(transport.publishCallCount == 5)
        courier.stop()
        transport.releaseAll()
        await courier.waitUntilIdle()
    }

    @Test func aCancelledCallThatNeverReturnsIsGivenUpAfterTheDrainTimeout() async {
        let world = CourierWorld()
        let (courier, transport) = stubbornCourier(world)
        courier.start()
        courier.setGroup(groupA)
        await transport.waitForParkedCalls(total: 1)

        tick(world, courier, 15)
        #expect(courier.callCounts().draining == 1)
        tick(world, courier, 59)
        #expect(courier.callCounts().draining == 1)
        #expect(transport.fetchCallCount == 1)
        tick(world, courier, 1)
        #expect(courier.callCounts().draining == 0)
        #expect(courier.callCounts().running == 1)
        await transport.waitForParkedCalls(total: 2)
        #expect(courier.recentLog().contains("a cancelled fetch did not return; its slot is free again"))

        courier.stop()
        transport.releaseAll()
        await courier.waitUntilIdle()
    }
}
