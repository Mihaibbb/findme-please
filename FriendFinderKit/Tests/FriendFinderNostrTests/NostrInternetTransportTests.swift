import Foundation
import FriendFinderKit
import Testing
@testable import FriendFinderNostr

@Suite(.timeLimit(.minutes(1)))
struct NostrInternetTransportTests {
    let session = FakeRelaySession()
    let scheduler = ManualNostrScheduler()
    let otherPhone: BitSecp256k1.SchnorrPrivateKey
    let group = GroupTag(rawValue: 0x0123_4567_89AB_CDEF)

    init() throws {
        otherPhone = try BitSecp256k1.SchnorrPrivateKey()
    }

    func makeTransport(
        _ urls: [URL] = [TestRelays.first, TestRelays.second],
        kind: Int = 1401
    ) -> NostrInternetTransport {
        var configuration = NostrTransportConfiguration()
        configuration.relayURLs = urls
        configuration.eventKind = kind
        return NostrInternetTransport(
            configuration: configuration,
            session: session,
            scheduler: scheduler,
            jitterUnit: { 0.5 }
        )
    }

    /// An event as another phone of the group would publish it.
    func packetEvent(
        _ packet: Data,
        tag: String? = nil,
        kind: Int = 1401,
        age: TimeInterval = 0,
        content: String? = nil
    ) throws -> NostrEvent {
        let createdAt = scheduler.now().addingTimeInterval(-age)
        return try makeSignedEvent(
            key: otherPhone,
            kind: kind,
            tags: [
                ["x", tag ?? group.hexString],
                ["expiration", String(Int(createdAt.timeIntervalSince1970) + 600)]
            ],
            content: content ?? packet.base64EncodedString(),
            createdAt: createdAt
        )
    }

    func reqFrame(on connection: FakeRelayConnection, for tag: GroupTag, index: Int = 0) async -> String {
        let matches: (String) -> Bool = { frame in
            frameType(frame) == "REQ"
                && (requestFilter(of: frame)["#x"] as? [String]) == [tag.hexString]
        }
        return await connection.waitForFrame(index: index, where: matches)
    }

    // MARK: - Publish

    @Test func publishSendsATaggedExpiringEventAndSucceedsOnFirstAcceptance() async throws {
        let transport = makeTransport()
        let packet = Data((0..<83).map { UInt8($0) })
        let publish = Task { try await transport.publish(packet, group: group) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        #expect(first.sent[0] == second.sent[0])
        #expect(frameType(first.sent[0]) == "EVENT")

        let sent = sentEvent(of: first.sent[0])
        let createdAt = try #require(sent["created_at"] as? Int)
        #expect(createdAt == Int(scheduler.now().timeIntervalSince1970))
        #expect(sent["kind"] as? Int == 1401)
        #expect(sent["tags"] as? [[String]] == [
            ["x", "0123456789abcdef"],
            ["expiration", String(createdAt + 600)]
        ])
        #expect(sent["content"] as? String == packet.base64EncodedString())
        let event = try NostrEvent(from: sent)
        #expect(event.isValidSignature())

        await first.deliver(okFrame(eventId: event.id, accepted: true))
        try await publish.value
    }

    @Test func publishFailsWithEveryRefusalReason() async throws {
        let transport = makeTransport()
        let publish = Task { try await transport.publish(Data([1, 2, 3]), group: group) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        await first.waitForSent(count: 1)
        await second.waitForSent(count: 1)
        let eventId = try #require(sentEvent(of: first.sent[0])["id"] as? String)
        await first.deliver(okFrame(eventId: eventId, accepted: false, reason: "blocked: kind 1401 not allowed"))
        await second.deliver(okFrame(eventId: eventId, accepted: false, reason: "pow: difficulty 8 required"))

        await #expect(throws: NostrTransportError.noRelayAccepted(reasons: [
            "first.example: blocked: kind 1401 not allowed",
            "second.example: pow: difficulty 8 required"
        ])) {
            try await publish.value
        }
        let statuses = await transport.relayStatuses()
        #expect(statuses.map(\.lastError) == [
            "OK false: blocked: kind 1401 not allowed",
            "OK false: pow: difficulty 8 required"
        ])
    }

    @Test func publishTimesOutWhenNoRelayAnswers() async throws {
        let transport = makeTransport()
        let publish = Task { try await transport.publish(Data([1, 2, 3]), group: group) }

        await session.connection(to: TestRelays.first).waitForSent(count: 1)
        await session.connection(to: TestRelays.second).waitForSent(count: 1)
        await scheduler.advance(by: 4.9)
        await scheduler.advance(by: 0.1)

        await #expect(throws: NostrTransportError.noRelayAccepted(reasons: [
            "first.example: no answer within 5 s",
            "second.example: no answer within 5 s"
        ])) {
            try await publish.value
        }
    }

    @Test func deadRelayDoesNotBlockTheOthers() async throws {
        session.onCreate { connection in
            if connection.url == TestRelays.first {
                connection.failSends(with: URLError(.cannotConnectToHost))
            }
        }
        let transport = makeTransport()
        let publish = Task { try await transport.publish(Data([1, 2, 3]), group: group) }

        await session.connection(to: TestRelays.first).waitUntilCancelled()
        let second = await session.connection(to: TestRelays.second)
        await second.waitForSent(count: 1)
        let eventId = try #require(sentEvent(of: second.sent[0])["id"] as? String)
        await second.deliver(okFrame(eventId: eventId, accepted: true))
        try await publish.value

        let statuses = await transport.relayStatuses()
        #expect(statuses[0].isConnected == false)
        #expect(statuses[0].lastError?.hasPrefix("connection failed") == true)
    }

    @Test func rejectsAnOversizedPacket() async throws {
        let transport = makeTransport()
        await #expect(throws: NostrTransportError.packetTooLarge) {
            try await transport.publish(Data(count: 257), group: group)
        }
        #expect(session.connections(to: TestRelays.first).isEmpty)
    }

    @Test func usesTheConfiguredKind() async throws {
        let transport = makeTransport([TestRelays.first], kind: 4313)
        let publish = Task { try await transport.publish(Data([9]), group: group) }
        let connection = await session.connection(to: TestRelays.first)
        await connection.waitForSent(count: 1)
        let sent = sentEvent(of: connection.sent[0])
        #expect(sent["kind"] as? Int == 4313)
        await connection.deliver(okFrame(eventId: try #require(sent["id"] as? String), accepted: true))
        try await publish.value

        let fetch = Task { try await transport.fetch(group: group, since: scheduler.now()) }
        let req = await reqFrame(on: connection, for: group)
        #expect(requestFilter(of: req)["kinds"] as? [Int] == [4313])
        await connection.deliver(eoseFrame(subscriptionId: try #require(subscriptionId(of: req))))
        _ = try await fetch.value
    }

    // MARK: - Fetch

    @Test func fetchSubscribesAndReturnsEventsFromBeforeAndAfterEOSEOnce() async throws {
        let transport = makeTransport()
        let since = scheduler.now().addingTimeInterval(-120)
        let fetch = Task { try await transport.fetch(group: group, since: since) }

        let first = await session.connection(to: TestRelays.first)
        let second = await session.connection(to: TestRelays.second)
        let req = await reqFrame(on: first, for: group)
        let filter = requestFilter(of: req)
        #expect(filter["kinds"] as? [Int] == [1401])
        #expect(filter["#x"] as? [String] == ["0123456789abcdef"])
        #expect(filter["since"] as? Int == Int(since.timeIntervalSince1970))
        let subId = try #require(subscriptionId(of: req))
        #expect(subscriptionId(of: await reqFrame(on: second, for: group)) == subId)

        let stored = try packetEvent(Data([1]), age: 60)
        await first.deliver(try eventFrame(subscriptionId: subId, event: stored))
        await second.deliver(try eventFrame(subscriptionId: subId, event: stored))
        await second.deliver(eoseFrame(subscriptionId: subId))
        #expect(try await fetch.value == [Data([1])])

        let live = try packetEvent(Data([2]))
        await first.deliver(try eventFrame(subscriptionId: subId, event: live))
        await second.deliver(try eventFrame(subscriptionId: subId, event: live))
        #expect(try await transport.fetch(group: group, since: since) == [Data([1]), Data([2])])
    }

    @Test func dropsInvalidEvents() async throws {
        let transport = makeTransport([TestRelays.first])
        let fetch = Task { try await transport.fetch(group: group, since: scheduler.now().addingTimeInterval(-300)) }
        let connection = await session.connection(to: TestRelays.first)
        let subId = try #require(subscriptionId(of: await reqFrame(on: connection, for: group)))

        var forged = try packetEvent(Data([1]))
        forged.sig = String(repeating: "0", count: 128)
        let otherGroup = try packetEvent(Data([2]), tag: "ffffffffffffffff")
        let otherKind = try packetEvent(Data([3]), kind: 1)
        let oversized = try packetEvent(Data(), content: String(repeating: "QUFB", count: 600))
        let notBase64 = try packetEvent(Data(), content: "not base64!")
        let decodesTooLarge = try packetEvent(Data(count: 257))
        let tooOld = try packetEvent(Data([4]), age: 601)
        let good = try packetEvent(Data([5]))

        for event in [forged, otherGroup, otherKind, oversized, notBase64, decodesTooLarge, tooOld, good] {
            await connection.deliver(try eventFrame(subscriptionId: subId, event: event))
        }
        await connection.deliver(eoseFrame(subscriptionId: subId))
        #expect(try await fetch.value == [Data([5])])
    }

    @Test func fetchFiltersTheBufferBySince() async throws {
        let transport = makeTransport([TestRelays.first])
        let now = scheduler.now()
        let fetch = Task { try await transport.fetch(group: group, since: now.addingTimeInterval(-300)) }
        let connection = await session.connection(to: TestRelays.first)
        let subId = try #require(subscriptionId(of: await reqFrame(on: connection, for: group)))
        await connection.deliver(try eventFrame(subscriptionId: subId, event: packetEvent(Data([1]), age: 100)))
        await connection.deliver(try eventFrame(subscriptionId: subId, event: packetEvent(Data([2]), age: 10)))
        await connection.deliver(eoseFrame(subscriptionId: subId))
        #expect(try await fetch.value == [Data([1]), Data([2])])

        #expect(try await transport.fetch(group: group, since: now.addingTimeInterval(-50)) == [Data([2])])
        #expect(try await transport.fetch(group: group, since: now.addingTimeInterval(-10)) == [Data([2])])
        #expect(try await transport.fetch(group: group, since: now.addingTimeInterval(-9.5)) == [Data([2])])
        #expect(try await transport.fetch(group: group, since: now.addingTimeInterval(1)) == [])
    }

    @Test func prunesPacketsAfterTenMinutes() async throws {
        let transport = makeTransport([TestRelays.first])
        let fetch = Task { try await transport.fetch(group: group, since: .distantPast) }
        let connection = await session.connection(to: TestRelays.first)
        let req = await reqFrame(on: connection, for: group)
        // A far-past `since` is clamped to the retention window.
        #expect(requestFilter(of: req)["since"] as? Int == Int(scheduler.now().timeIntervalSince1970) - 600)
        let subId = try #require(subscriptionId(of: req))
        await connection.deliver(try eventFrame(subscriptionId: subId, event: packetEvent(Data([1]))))
        await connection.deliver(eoseFrame(subscriptionId: subId))
        #expect(try await fetch.value == [Data([1])])

        await scheduler.advance(by: 600)
        #expect(try await transport.fetch(group: group, since: .distantPast) == [Data([1])])
        await scheduler.advance(by: 1)
        #expect(try await transport.fetch(group: group, since: .distantPast) == [])
    }

    @Test func firstFetchReturnsAfterTimeoutWithoutEOSE() async throws {
        let transport = makeTransport([TestRelays.first])
        let fetch = Task { try await transport.fetch(group: group, since: scheduler.now().addingTimeInterval(-60)) }
        let connection = await session.connection(to: TestRelays.first)
        let subId = try #require(subscriptionId(of: await reqFrame(on: connection, for: group)))
        await connection.deliver(try eventFrame(subscriptionId: subId, event: packetEvent(Data([7]))))
        await scheduler.advance(by: 3)
        #expect(try await fetch.value == [Data([7])])
    }

    @Test func ninthGroupClosesTheLeastRecentlyFetched() async throws {
        let transport = makeTransport([TestRelays.first])
        let tags = (1...9).map { GroupTag(rawValue: UInt64($0)) }
        let since = scheduler.now().addingTimeInterval(-60)
        var subIds: [GroupTag: String] = [:]

        func firstFetch(_ tag: GroupTag) async throws {
            let fetch = Task { try await transport.fetch(group: tag, since: since) }
            let connection = await session.connection(to: TestRelays.first)
            let subId = try #require(subscriptionId(of: await reqFrame(on: connection, for: tag)))
            subIds[tag] = subId
            await connection.deliver(eoseFrame(subscriptionId: subId))
            _ = try await fetch.value
        }

        for tag in tags.prefix(8) {
            try await firstFetch(tag)
        }
        _ = try await transport.fetch(group: tags[0], since: since) // tags[1] is now the least recent
        let connection = await session.connection(to: TestRelays.first)
        #expect(!connection.sent.contains { frameType($0) == "CLOSE" })

        try await firstFetch(tags[8])
        let closes = connection.sent.filter { frameType($0) == "CLOSE" }
        #expect(closes.count == 1)
        #expect(subscriptionId(of: closes[0]) == subIds[tags[1]])
    }

    // MARK: - Reconnect and shutdown

    @Test func reconnectResubscribesFromTheNewestPacket() async throws {
        let transport = makeTransport([TestRelays.first])
        let fetch = Task { try await transport.fetch(group: group, since: scheduler.now().addingTimeInterval(-300)) }
        let connection = await session.connection(to: TestRelays.first)
        let subId = try #require(subscriptionId(of: await reqFrame(on: connection, for: group)))
        let event = try packetEvent(Data([1]), age: 20)
        await connection.deliver(try eventFrame(subscriptionId: subId, event: event))
        await connection.deliver(eoseFrame(subscriptionId: subId))
        _ = try await fetch.value

        await connection.fail(with: URLError(.networkConnectionLost))
        await scheduler.advance(by: 0.5)
        #expect(session.connections(to: TestRelays.first).count == 1)
        await scheduler.advance(by: 0.5)
        let reconnected = await session.connection(to: TestRelays.first, index: 1)
        let req = await reqFrame(on: reconnected, for: group)
        #expect(subscriptionId(of: req) == subId)
        #expect(requestFilter(of: req)["since"] as? Int == event.created_at - 5)

        // The same event again after the reconnect is not returned twice.
        await reconnected.deliver(try eventFrame(subscriptionId: subId, event: event))
        #expect(try await transport.fetch(group: group, since: .distantPast) == [Data([1])])
    }

    @Test func shutdownThenReuse() async throws {
        let transport = makeTransport([TestRelays.first])
        let fetch = Task { try await transport.fetch(group: group, since: scheduler.now()) }
        let connection = await session.connection(to: TestRelays.first)
        _ = await reqFrame(on: connection, for: group)

        await transport.shutdown()
        #expect(try await fetch.value == [])
        #expect(connection.cancelled)
        #expect(await transport.relayStatuses().map(\.isConnected) == [false])

        let publish = Task { try await transport.publish(Data([1]), group: group) }
        let fresh = await session.connection(to: TestRelays.first, index: 1)
        await fresh.waitForSent(count: 1)
        let eventId = try #require(sentEvent(of: fresh.sent[0])["id"] as? String)
        await fresh.deliver(okFrame(eventId: eventId, accepted: true))
        try await publish.value

        let refetch = Task { try await transport.fetch(group: group, since: scheduler.now()) }
        let req = await reqFrame(on: fresh, for: group)
        await fresh.deliver(eoseFrame(subscriptionId: try #require(subscriptionId(of: req))))
        #expect(try await refetch.value == [])
    }
}
