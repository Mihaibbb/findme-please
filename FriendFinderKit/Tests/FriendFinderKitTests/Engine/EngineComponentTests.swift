import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct FriendTableTests {
    private let me = FriendID(rawValue: 1)
    private let ana = FriendID(rawValue: 0x0102_0304_0506_0708)
    private let now: UInt64 = 1_797_076_800_000

    private func position(_ id: FriendID, latitude: Double = 44.5, state: PositionPacket.State? = nil) -> GroupPacket {
        let fix = PositionPacket.Fix(
            time: Date(timeIntervalSince1970: 1_797_076_790),
            coordinate: Coordinate(latitude: latitude, longitude: 26),
            accuracyMeters: 9
        )
        return .position(PositionPacket(memberID: id, state: state ?? .fix(fix), battery: 61))
    }

    @Test func replayRuleIsPerMemberAndType() {
        var table = FriendTable()
        #expect(table.accept(position(ana), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
            == .success(.init(isFirstFromMember: true, nameChanged: false)))
        // Same sentAt, same type: replay.
        #expect(table.accept(position(ana), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now) == .failure(.replayed))
        // Older: replay.
        #expect(table.accept(position(ana), sentAtMillis: now - 1, source: .bluetooth, myID: me, nowMillis: now) == .failure(.replayed))
        // Same sentAt, other type: accepted.
        let profile = GroupPacket.profile(ProfilePacket(memberID: ana, name: "Ana"))
        #expect(table.accept(profile, sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
            == .success(.init(isFirstFromMember: false, nameChanged: true)))
        // Another member with the same sentAt: accepted.
        #expect((try? table.accept(position(FriendID(rawValue: 9)), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now).get()) != nil)
        // Newer: accepted, and the newest position wins.
        #expect((try? table.accept(position(ana, latitude: 45), sentAtMillis: now + 1, source: .bluetooth, myID: me, nowMillis: now).get()) != nil)
        #expect(table.states.first { $0.id == ana }?.coordinate?.latitude == 45)
    }

    @Test func futureAndOwnPacketsAreRejected() {
        var table = FriendTable()
        #expect(table.accept(position(ana), sentAtMillis: now + 120_001, source: .bluetooth, myID: me, nowMillis: now) == .failure(.fromTheFuture))
        #expect((try? table.accept(position(ana), sentAtMillis: now + 120_000, source: .bluetooth, myID: me, nowMillis: now).get()) != nil)
        #expect(table.accept(position(me), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now) == .failure(.ownPacket))
        #expect(table.states.map(\.id) == [ana])
    }

    @Test func projection() {
        var table = FriendTable()
        _ = table.accept(position(ana), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        var state = table.states[0]
        #expect(state.coordinate == Coordinate(latitude: 44.5, longitude: 26))
        #expect(state.updatedAt == Date(timeIntervalSince1970: 1_797_076_790))
        #expect(state.accuracyMeters == 9)
        #expect(state.battery == 61)
        #expect(state.name == "")
        #expect(state.isPaused == false)

        _ = table.accept(position(ana, state: .paused), sentAtMillis: now + 1, source: .bluetooth, myID: me, nowMillis: now)
        state = table.states[0]
        #expect(state.isPaused)
        #expect(state.coordinate == nil)
        #expect(state.updatedAt == nil)

        _ = table.accept(position(ana, state: .noFix), sentAtMillis: now + 2, source: .bluetooth, myID: me, nowMillis: now)
        state = table.states[0]
        #expect(state.isPaused == false)
        #expect(state.coordinate == nil)
    }

    @Test func restoredNamesAndSorting() {
        var table = FriendTable(restoring: [
            PersistedState.KnownFriend(memberID: 3, name: "zoe"),
            PersistedState.KnownFriend(memberID: 2, name: "Bogdan"),
        ], nowMillis: now)
        _ = table.accept(.profile(ProfilePacket(memberID: ana, name: "ana")), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        #expect(table.states.map(\.name) == ["ana", "Bogdan", "zoe"])
        #expect(table.states.allSatisfy { $0.coordinate == nil })
        #expect(table.knownFriends.map(\.memberID) == [2, 3, ana.rawValue])
        // A restored member's first packet counts as the first one heard since launch.
        let result = table.accept(position(FriendID(rawValue: 2)), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        #expect(result == .success(.init(isFirstFromMember: true, nameChanged: false)))
    }

    @Test func noFixKeepsTheLastCoordinateAndPausedClearsIt() {
        var table = FriendTable()
        _ = table.accept(position(ana), sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        _ = table.accept(position(ana, state: .noFix), sentAtMillis: now + 1, source: .bluetooth, myID: me, nowMillis: now)
        var state = table.states[0]
        #expect(state.coordinate == Coordinate(latitude: 44.5, longitude: 26))
        #expect(state.updatedAt == Date(timeIntervalSince1970: 1_797_076_790))
        #expect(state.isPaused == false)

        _ = table.accept(position(ana, state: .paused), sentAtMillis: now + 2, source: .bluetooth, myID: me, nowMillis: now)
        state = table.states[0]
        #expect(state.isPaused)
        #expect(state.coordinate == nil)

        _ = table.accept(position(ana, latitude: 45), sentAtMillis: now + 3, source: .bluetooth, myID: me, nowMillis: now)
        #expect(table.states[0].coordinate?.latitude == 45)
    }

    @Test func silentMembersAgeOut() {
        let hour = FriendTable.silenceLimitMillis
        var table = FriendTable(restoring: [PersistedState.KnownFriend(memberID: 3, name: "zoe")], nowMillis: now)
        _ = table.accept(position(ana), sentAtMillis: now + 1000, source: .bluetooth, myID: me, nowMillis: now + 1000)
        #expect(table.removeSilentMembers(nowMillis: now + hour) == 0)
        #expect(table.removeSilentMembers(nowMillis: now + hour + 1) == 1)
        #expect(table.states.map(\.id) == [ana])
        #expect(table.removeSilentMembers(nowMillis: now + 1000 + hour + 1) == 1)
        #expect(table.states.isEmpty)
        // A clock that stepped back removes nobody.
        _ = table.accept(position(ana), sentAtMillis: now + 5000, source: .bluetooth, myID: me, nowMillis: now + 5000)
        #expect(table.removeSilentMembers(nowMillis: now) == 0)
    }

    @Test func tableIsCappedEvictingTheLeastRecentlyHeard() {
        var table = FriendTable()
        for index in 0..<FriendTable.capacity {
            let id = FriendID(rawValue: UInt64(100 + index))
            _ = table.accept(position(id), sentAtMillis: now + UInt64(index), source: .bluetooth, myID: me, nowMillis: now + UInt64(index))
        }
        // The first member is heard again, so the second is now the least recently heard.
        _ = table.accept(position(FriendID(rawValue: 100)), sentAtMillis: now + 1000, source: .bluetooth, myID: me, nowMillis: now + 1000)
        _ = table.accept(position(ana), sentAtMillis: now + 1001, source: .bluetooth, myID: me, nowMillis: now + 1001)
        let ids = Set(table.states.map(\.id))
        #expect(ids.count == FriendTable.capacity)
        #expect(ids.contains(ana))
        #expect(ids.contains(FriendID(rawValue: 100)))
        #expect(!ids.contains(FriendID(rawValue: 101)))

        let many = (0..<100).map { PersistedState.KnownFriend(memberID: UInt64($0), name: "m\($0)") }
        #expect(FriendTable(restoring: many, nowMillis: now).states.count == FriendTable.capacity)
    }
}

@Suite struct PacketSealerTests {
    private let key = GroupKey(rawValue: Data(0..<32))!
    private let header = MeshFrameHeader(
        type: .position, ttl: 7, sentAtMillis: 1_797_076_800_123,
        payloadLength: UInt16(PacketSealer.payloadLength(plaintextCount: PositionPacket.encodedSize)),
        senderID: SessionID(rawValue: 0xa1a2_a3a4_a5a6_a7a8)
    )

    private var packet: GroupPacket {
        .position(PositionPacket(memberID: FriendID(rawValue: 0x0102_0304_0506_0708), state: .noFix, battery: nil))
    }

    @Test func sealsToTheWireSizesAndOpens() throws {
        let cipher = GroupCipher(key: key)
        let frame = try PacketSealer.seal(try packet.encoded(), header: header, cipher: cipher)
        #expect(PacketSealer.payloadLength(plaintextCount: 24) == 60)
        #expect(frame.encoded().count == 82)
        #expect(frame.groupTag == cipher.tag)
        #expect(PacketSealer.open(frame, cipher: cipher) == .packet(packet))

        // ttl is not authenticated: a relay may change it.
        var relayed = frame
        relayed.header.ttl = 3
        #expect(PacketSealer.open(relayed, cipher: cipher) == .packet(packet))

        let profile = GroupPacket.profile(ProfilePacket(memberID: FriendID(rawValue: 7), name: "Ioana"))
        var profileHeader = header
        profileHeader.type = .profile
        profileHeader.payloadLength = UInt16(PacketSealer.payloadLength(plaintextCount: 15))
        let profileFrame = try PacketSealer.seal(try profile.encoded(), header: profileHeader, cipher: cipher)
        #expect(PacketSealer.open(profileFrame, cipher: cipher) == .packet(profile))
    }

    @Test func rejectsOtherGroupsTamperingAndRewrittenHeaders() throws {
        let cipher = GroupCipher(key: key)
        let frame = try PacketSealer.seal(try packet.encoded(), header: header, cipher: cipher)

        let other = GroupCipher(key: GroupKey.generate())
        #expect(PacketSealer.open(frame, cipher: other) == .notOurGroup)

        var flipped = frame
        flipped.payload[flipped.payload.startIndex + 30] ^= 0x80
        #expect(PacketSealer.open(flipped, cipher: cipher) == .authenticationFailed)

        var rewritten = frame
        rewritten.header.sentAtMillis += 1
        #expect(PacketSealer.open(rewritten, cipher: cipher) == .authenticationFailed)

        var retyped = frame
        retyped.header.type = .profile
        #expect(PacketSealer.open(retyped, cipher: cipher) == .authenticationFailed)
    }

    @Test func plaintextThatDoesNotDecodeIsMalformed() throws {
        let cipher = GroupCipher(key: key)
        let garbage = Data(repeating: 0x09, count: 24) // version 9
        let frame = try PacketSealer.seal(garbage, header: header, cipher: cipher)
        #expect(PacketSealer.open(frame, cipher: cipher) == .malformed)
    }

    @Test func wireAccuracyClamps() {
        #expect(FriendFinderEngine.wireAccuracy(12.4) == 12)
        #expect(FriendFinderEngine.wireAccuracy(254.6) == 254)
        #expect(FriendFinderEngine.wireAccuracy(1_000) == 254)
        #expect(FriendFinderEngine.wireAccuracy(-1) == nil)
        #expect(FriendFinderEngine.wireAccuracy(.nan) == nil)
        #expect(FriendFinderEngine.wireAccuracy(.infinity) == nil)
    }

    @Test func statusMappings() {
        #expect(FriendFinderEngine.permission(.restricted) == .denied)
        #expect(FriendFinderEngine.permission(.denied) == .denied)
        #expect(FriendFinderEngine.permission(.always) == .always)
        #expect(FriendFinderEngine.bluetoothStatus(.unauthorized) == .unauthorized)
        #expect(FriendFinderEngine.bluetoothStatus(.poweredOff) == .poweredOff)
    }
}

@Suite struct BroadcasterTests {
    @Test func replaysLatestThenChanges() async {
        let broadcaster = Broadcaster<Int>(initial: 1, replaysLatest: true, bufferSize: 1)
        var first = broadcaster.stream().makeAsyncIterator()
        #expect(await first.next() == 1)
        broadcaster.update(2)
        broadcaster.update(2) // unchanged: not sent
        var second = broadcaster.stream().makeAsyncIterator()
        #expect(await second.next() == 2)
        broadcaster.update(3)
        broadcaster.update(4)
        #expect(await first.next() == 4) // newest only
        #expect(await second.next() == 4)
        broadcaster.finish()
        #expect(await first.next() == nil)
        var late = broadcaster.stream().makeAsyncIterator()
        #expect(await late.next() == nil)
    }

    @Test func eventsAreNotReplayedAndKeepNewestSixteen() async {
        let broadcaster = Broadcaster<Int>(initial: nil, replaysLatest: false, bufferSize: 16)
        broadcaster.send(0)
        let stream = broadcaster.stream()
        for value in 1...20 {
            broadcaster.send(value)
        }
        broadcaster.finish()
        var received: [Int] = []
        for await value in stream {
            received.append(value)
        }
        #expect(received == Array(5...20))
    }

    @Test func finishedSubscriberIsRemoved() async {
        let broadcaster = Broadcaster<Int>(initial: 0, replaysLatest: true, bufferSize: 1)
        let kept = broadcaster.stream()
        let task = Task {
            var iterator = broadcaster.stream().makeAsyncIterator()
            _ = await iterator.next()
            _ = await iterator.next() // waits until cancelled
        }
        task.cancel()
        await task.value
        #expect(broadcaster.subscriberCount == 1)
        broadcaster.send(5)
        var iterator = kept.makeAsyncIterator()
        #expect(await iterator.next() == 5)
    }

    @Test func deinitFinishesStreams() async {
        var broadcaster: Broadcaster<Int>? = Broadcaster(initial: 7, replaysLatest: true, bufferSize: 1)
        var iterator = broadcaster!.stream().makeAsyncIterator()
        broadcaster = nil
        #expect(await iterator.next() == 7)
        #expect(await iterator.next() == nil)
    }
}
