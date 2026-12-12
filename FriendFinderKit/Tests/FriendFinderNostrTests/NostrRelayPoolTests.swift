import Foundation
import Testing
@testable import FriendFinderNostr

@Suite(.timeLimit(.minutes(1)))
struct NostrRelayPoolTests {
    let session = FakeRelaySession()
    let scheduler = ManualNostrScheduler()
    let key: BitSecp256k1.SchnorrPrivateKey

    init() throws {
        key = try BitSecp256k1.SchnorrPrivateKey()
    }

    func makePool(_ urls: [URL] = [TestRelays.first, TestRelays.second]) -> NostrRelayPool {
        NostrRelayPool(relayURLs: urls, session: session, scheduler: scheduler, jitterUnit: { 0.5 })
    }

    func makeEvent(content: String = "AQID", tag: String = "0123456789abcdef") throws -> NostrEvent {
        try makeSignedEvent(key: key, tags: [["x", tag]], content: content, createdAt: scheduler.now())
    }

    @Test func publishSucceedsOnFirstAcceptance() async throws {
        let pool = makePool()
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        #expect(frameType(first.sent[0]) == "EVENT")

        await second.deliver(okFrame(eventId: event.id, accepted: true))
        #expect(await publish.value == .accepted(by: TestRelays.second))
        #expect(scheduler.pendingCount == 0) // the timeout was cancelled
    }

    @Test func publishCollectsEveryRefusal() async throws {
        let pool = makePool()
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        await first.deliver(okFrame(eventId: event.id, accepted: false, reason: "blocked: kind not allowed"))
        await second.deliver(okFrame(eventId: event.id, accepted: false, reason: "rate-limited: slow down"))

        #expect(await publish.value == .rejected(reasons: [
            "first.example: blocked: kind not allowed",
            "second.example: rate-limited: slow down"
        ]))
        let statuses = await pool.statuses()
        #expect(statuses.map(\.lastError) == [
            "OK false: blocked: kind not allowed",
            "OK false: rate-limited: slow down"
        ])
    }

    @Test func publishTimesOut() async throws {
        let pool = makePool()
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        await first.deliver(okFrame(eventId: event.id, accepted: false, reason: "invalid: nope"))
        await scheduler.advance(by: 5)

        #expect(await publish.value == .rejected(reasons: [
            "first.example: invalid: nope",
            "second.example: no answer within 5 s"
        ]))
    }

    @Test func deadRelayDoesNotBlockTheOthers() async throws {
        session.onCreate { connection in
            if connection.url == TestRelays.first {
                connection.failSends(with: URLError(.notConnectedToInternet))
            }
        }
        let pool = makePool()
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }

        let first = await session.connection(to: TestRelays.first)
        await first.waitUntilCancelled()
        let second = await session.connection(to: TestRelays.second)
        await second.waitForSent(count: 1)
        await second.deliver(okFrame(eventId: event.id, accepted: true))

        #expect(await publish.value == .accepted(by: TestRelays.second))
    }

    @Test func authRequiredRelayIsSkipped() async throws {
        let pool = makePool()
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        await first.deliver(okFrame(eventId: event.id, accepted: false, reason: "auth-required: sign in"))
        #expect(first.cancelled)
        await second.deliver(okFrame(eventId: event.id, accepted: true))
        #expect(await publish.value == .accepted(by: TestRelays.second))

        let next = try makeEvent(content: "BAUG")
        let republish = Task { await pool.publish(next, timeout: 5) }
        await second.waitForSent(count: 2)
        await second.deliver(okFrame(eventId: next.id, accepted: true))
        #expect(await republish.value == .accepted(by: TestRelays.second))
        #expect(session.connections(to: TestRelays.first).count == 1)
        #expect(await pool.statuses()[0].lastError == "requires authentication (NIP-42); skipped")
    }

    @Test func subscriptionDeliversVerifiedEventsAndEOSE() async throws {
        let pool = makePool([TestRelays.first])
        let received = Recorder<String>()
        let eoses = Recorder<URL>()
        let handlers = NostrSubscriptionHandlers(
            onEvent: { event, _ in received.append(event.content); return true },
            onEOSE: { url in eoses.append(url) }
        )
        let filter = NostrFilter.groupDrops(kind: 1401, tagHex: "0123456789abcdef", since: 1_765_499_000)
        await pool.subscribe(id: "sub1", filter: filter, handlers: handlers)

        let connection = await session.connection(to: TestRelays.first)
        await connection.waitForSent(count: 1)
        #expect(connection.sent[0] == ##"["REQ","sub1",{"#x":["0123456789abcdef"],"kinds":[1401],"since":1765499000}]"##)

        let good = try makeEvent(content: "AQID")
        var forged = try makeEvent(content: "BAUG")
        forged.sig = String(repeating: "ab", count: 64)
        let huge = try makeEvent(content: String(repeating: "A", count: 3000))

        await connection.deliver(try eventFrame(subscriptionId: "sub1", event: forged))
        await connection.deliver(try eventFrame(subscriptionId: "sub1", event: huge))
        await connection.deliver(try eventFrame(subscriptionId: "other", event: good))
        await connection.deliver(try eventFrame(subscriptionId: "sub1", event: good))
        await connection.deliver(eoseFrame(subscriptionId: "sub1"))

        #expect(received.values == ["AQID"])
        #expect(eoses.values == [TestRelays.first])
    }

    @Test func reconnectsWithBackoffAndResubscribesFromNewestEvent() async throws {
        // Without a pong the attempts are not reset, so the backoff keeps growing.
        session.onCreate { $0.setAnswersPings(false) }
        let pool = makePool([TestRelays.first])
        let handlers = NostrSubscriptionHandlers(onEvent: { _, _ in true }, onEOSE: { _ in })
        let filter = NostrFilter.groupDrops(kind: 1401, tagHex: "0123456789abcdef", since: 1_765_499_000)
        await pool.subscribe(id: "sub1", filter: filter, handlers: handlers)

        let connection = await session.connection(to: TestRelays.first)
        await connection.waitForSent(count: 1)
        let event = try makeSignedEvent(
            key: key, tags: [["x", "0123456789abcdef"]], content: "AQID",
            createdAt: scheduler.now().addingTimeInterval(-30)
        )
        await connection.deliver(try eventFrame(subscriptionId: "sub1", event: event))

        // First failure: backoff of 1 s (attempt 1, no jitter).
        await connection.fail(with: URLError(.networkConnectionLost))
        #expect(await pool.statuses()[0].isConnected == false)
        await scheduler.advance(by: 0.9)
        #expect(session.connections(to: TestRelays.first).count == 1)
        await scheduler.advance(by: 0.1)
        let second = await session.connection(to: TestRelays.first, index: 1)
        let req = await second.waitForFrame { frameType($0) == "REQ" }
        #expect(requestFilter(of: req)["since"] as? Int == event.created_at - 5)

        // Second failure: 2 s.
        await second.fail(with: URLError(.networkConnectionLost))
        await scheduler.advance(by: 1.9)
        #expect(session.connections(to: TestRelays.first).count == 2)
        await scheduler.advance(by: 0.1)
        _ = await session.connection(to: TestRelays.first, index: 2)
    }

    @Test func closedSubscriptionIsRetriedWithBackoff() async throws {
        let pool = makePool([TestRelays.first])
        let handlers = NostrSubscriptionHandlers(onEvent: { _, _ in true }, onEOSE: { _ in })
        let filter = NostrFilter.groupDrops(kind: 1401, tagHex: "0123456789abcdef", since: 1_765_499_000)
        await pool.subscribe(id: "sub1", filter: filter, handlers: handlers)

        let connection = await session.connection(to: TestRelays.first)
        await connection.waitForSent(count: 1)
        await connection.deliver(#"["CLOSED","sub1","error: shutting down idle subscription"]"#)
        await connection.deliver(#"["NOTICE","hello"]"#)
        await scheduler.advance(by: 0.9)
        #expect(connection.sent.count == 1)
        await scheduler.advance(by: 0.1)
        #expect(connection.sent.count == 2)
        #expect(frameType(connection.sent[1]) == "REQ")
    }

    @Test func unsubscribeSendsClose() async throws {
        let pool = makePool([TestRelays.first])
        let handlers = NostrSubscriptionHandlers(onEvent: { _, _ in true }, onEOSE: { _ in })
        await pool.subscribe(id: "sub1", filter: NostrFilter(), handlers: handlers)
        await pool.unsubscribe(id: "sub1")
        let connection = await session.connection(to: TestRelays.first)
        #expect(connection.sent.last == #"["CLOSE","sub1"]"#)
    }

    @Test func shutdownThenReuse() async throws {
        let pool = makePool([TestRelays.first])
        let event = try makeEvent()
        let publish = Task { await pool.publish(event, timeout: 5) }
        let connection = await session.connection(to: TestRelays.first)
        await connection.waitForSent(count: 1)
        await pool.shutdown()
        #expect(await publish.value == .rejected(reasons: ["transport shut down"]))
        #expect(connection.cancelled)

        let next = try makeEvent(content: "BAUG")
        let republish = Task { await pool.publish(next, timeout: 5) }
        let fresh = await session.connection(to: TestRelays.first, index: 1)
        await fresh.waitForSent(count: 1)
        await fresh.deliver(okFrame(eventId: next.id, accepted: true))
        #expect(await republish.value == .accepted(by: TestRelays.first))
    }
}

/// Collects values from `@Sendable` callbacks.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func append(_ value: Value) {
        lock.lock(); defer { lock.unlock() }
        stored.append(value)
    }

    var values: [Value] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
}
