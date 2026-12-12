import Foundation
import Testing
@testable import FriendFinderKit

/// The frames `client` stored on the harness's internet, decoded, oldest `sentAt` first.
func storedFrames(_ h: EngineHarness, client: String) -> [MeshFrame] {
    h.internet.allPackets
        .filter { $0.client == client }
        .compactMap { try? InternetPacket.decode($0.packet).frame }
        .sorted { $0.header.sentAtMillis < $1.header.sentAtMillis }
}

/// The packets `client` stored on the internet that open with `key`, oldest `sentAt` first.
func storedPackets(_ h: EngineHarness, client: String, key: GroupKey) -> [(frame: MeshFrame, packet: GroupPacket)] {
    let cipher = GroupCipher(key: key)
    return storedFrames(h, client: client).compactMap { frame in
        guard case .packet(let packet) = PacketSealer.open(frame, cipher: cipher) else { return nil }
        return (frame, packet)
    }
}

/// The positions `client` stored on the internet, with their `sentAt`.
func storedPositions(_ h: EngineHarness, client: String, key: GroupKey) -> [(sentAt: Date, position: PositionPacket)] {
    storedPackets(h, client: client, key: key).compactMap { entry in
        guard case .position(let position) = entry.packet else { return nil }
        return (entry.frame.header.sentAt, position)
    }
}

/// `a` ("Ana") creates a group, `c` ("Cora") joins; both have internet, no Bluetooth link; both start.
func makeInternetPair(_ h: EngineHarness) async throws -> (EngineNode, EngineNode) {
    let a = h.makeNode("a", displayName: "Ana", internet: true)
    let c = h.makeNode("c", displayName: "Cora", internet: true)
    let invite = a.engine.createGroup()
    try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
    try await a.engine.start()
    try await c.engine.start()
    await h.settleAsync()
    return (a, c)
}

private let northOf25Meters = 25.0 / 111_195.0

@Suite(.timeLimit(.minutes(1))) struct EngineInternetTests {
    // MARK: Bridge

    @Test(arguments: [false, true])
    func memberWithoutInternetIsSeenThroughABridge(bridgeInSameGroup: Bool) async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana")
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        let c = h.makeNode("c", displayName: "Cora", internet: true)
        let invite = a.engine.createGroup()
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        if bridgeInSameGroup {
            try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        } else {
            _ = b.engine.createGroup()
        }
        for node in [a, b, c] {
            try await node.engine.start()
        }
        let fix = h.fix(latitude: 44.4267674, longitude: 26.1025384)
        h.emitFix(fix, on: a)
        h.network.connect(a.link, b.link)
        await h.settleAsync()
        await h.advanceAsync(10)

        let seen = try #require(c.friend(a.memberID))
        #expect(seen.name == "Ana")
        #expect(seen.source == .bridge)
        let coordinate = try #require(seen.coordinate)
        #expect(abs(coordinate.latitude - 44.4267674) < 1e-6)
        #expect(abs(coordinate.longitude - 26.1025384) < 1e-6)
        #expect(seen.updatedAt == fix.timestamp)
        #expect(c.link.links().isEmpty)
        #expect(a.internet == nil)
        #expect((b.engine.currentInternetStatus()?.counters.bridged ?? 0) >= 2)
    }

    // MARK: Source

    @Test func membersOnlineWithoutALinkSeeEachOtherOverTheInternet() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        h.emitFix(h.fix(), on: a)
        await h.advanceAsync(10)

        let seen = try #require(c.friend(a.memberID))
        #expect(seen.source == .internet)
        #expect(seen.coordinate != nil)
        #expect(c.engine.currentStatus().internetReachable)
        #expect(c.engine.currentDiagnostics().lastInternetPacketAt != nil)
        #expect(a.engine.currentDiagnostics().lastInternetPublishAt != nil)
        #expect(a.engine.currentDiagnostics().lastInternetError == nil)
        #expect(c.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix(" internet reachable") })
    }

    @Test func linkedMembersShowBluetoothWhenTheBluetoothCopyComesFirst() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        let link = h.network.connect(a.link, c.link)
        h.emitFix(h.fix(), on: a)
        await h.settleAsync()
        // 28 s: `a` publishes at 3, 12 and 21 s and `c` fetches every 5 s from 0, so no
        // publish lands on the same step as a fetch. On a shared step the courier's upload and
        // fetch tasks can finish before the harness delivers the Bluetooth copy, and the
        // internet copy would come first, which is not what this test is about.
        await h.advanceAsync(28)

        #expect(c.friend(a.memberID)?.source == .bluetooth)
        // `a` published its own frames, but `c` had heard each of them over Bluetooth first
        // (and offered it to the bridge): the courier turned the internet copies away. The
        // exceptions are the profiles `a` published to the internet alone (at start and when
        // the internet became reachable).
        let aSession = a.engine.sessionID
        let publishedByA = storedFrames(h, client: "a").filter { $0.header.senderID == aSession }
        let sentOverBluetooth = Set(a.link.sentGroupFrames(on: link.onA).map(IngressLinkRegistry.messageID(for:)))
        let internetOnly = publishedByA.filter { !sentOverBluetooth.contains(IngressLinkRegistry.messageID(for: $0)) }
        #expect(!internetOnly.isEmpty && internetOnly.allSatisfy { $0.header.type == .profile })
        #expect(publishedByA.count - internetOnly.count >= 2)
        let internet = try #require(c.engine.currentInternetStatus())
        #expect(internet.counters.duplicates >= publishedByA.count - internetOnly.count)
        let counters = c.engine.currentGroupCounters()
        // What the courier did deliver were `c`'s own frames, bridged back up by `a`, and
        // those profiles.
        #expect(internet.counters.fetched == counters.ownPackets + internetOnly.count)
        #expect(counters.sourceUpgrades == 0)
        #expect(counters.decryptFailures == 0)
        // Even if a copy reached the engine, a worse transport would not change the source.
        let published = try #require(publishedByA.last { $0.header.type == .position })
        c.engine.ingestForTesting(published, source: .internet)
        #expect(c.friend(a.memberID)?.source == .bluetooth)
        #expect(c.engine.currentGroupCounters().replayed == counters.replayed + 1)
    }

    @Test func aBluetoothCopyOfAFrameFetchedFromTheInternetUpgradesTheSource() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        // A raw neighbour of `c`, used to carry `a`'s exact frame over Bluetooth later.
        let raw = h.network.makeNode(name: "raw")
        raw.setEventHandler { _ in }
        raw.start()
        h.network.connect(raw, c.link)
        h.emitFix(h.fix(), on: a)
        await h.settleAsync()
        await h.advanceAsync(5) // a publishes at 3 s, c fetches at 5 s

        #expect(c.friend(a.memberID)?.source == .internet)
        let accepted = c.engine.currentGroupCounters().accepted
        let published = try #require(storedFrames(h, client: "a").last {
            $0.header.type == .position && $0.header.senderID == a.engine.sessionID
        })
        var overBluetooth = published
        overBluetooth.header.ttl = 7
        raw.send(overBluetooth.encoded(), to: .all)
        await h.settleAsync()

        let seen = try #require(c.friend(a.memberID))
        #expect(seen.source == .bluetooth)
        let counters = c.engine.currentGroupCounters()
        #expect(counters.sourceUpgrades == 1)
        #expect(counters.accepted == accepted)
        // `c` already had that frame from the internet: it is not bridged back up.
        #expect(storedFrames(h, client: "c").allSatisfy { $0.header.senderID == c.engine.sessionID })

        // A worse copy of the same frame changes nothing.
        c.engine.ingestForTesting(try InternetPacket.decode(InternetPacket.encode(frame: published, bridged: true)).frame, source: .bridge)
        #expect(c.friend(a.memberID)?.source == .bluetooth)
        #expect(c.engine.currentGroupCounters().sourceUpgrades == 1)
    }

    // MARK: Cadence

    @Test func internetCadenceFollowsTimeMovementAndState() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        let listener = try await h.makeListener("l")
        try await a.engine.start()
        h.network.connect(a.link, listener.link)
        let base = h.fix()
        h.emitFix(base, on: a)
        await h.settleAsync()

        // Stationary: every 9 s (the first Bluetooth send 7 s after the last), not every 3 s.
        await h.advanceAsync(50)
        let stationary = storedPositions(h, client: "a", key: key)
        #expect(stationary.count >= 5)
        for (earlier, later) in zip(stationary, stationary.dropFirst()) {
            let gap = later.sentAt.timeIntervalSince(earlier.sentAt)
            #expect(gap >= 7 && gap < 10)
        }
        let link = try #require(a.link.linkIDs(to: listener.link).first)
        let bluetoothPositions = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }
        // Standing still, Bluetooth gets every second round, plus every round that publishes
        // (docs/DECISIONS.md 57): 2 rounds in 3.
        #expect(bluetoothPositions.count >= 10 && bluetoothPositions.count <= 12)

        // A 25 m move goes out with the next position, not 9 s after the last publish.
        var waited: TimeInterval = 0
        while storedPositions(h, client: "a", key: key).count == stationary.count {
            await h.advanceAsync(0.25)
            waited += 0.25
            try #require(waited < 10)
        }
        let beforeMove = storedPositions(h, client: "a", key: key)
        let lastStationary = try #require(beforeMove.last).sentAt
        await h.advanceAsync(1)
        let moved = h.fix(latitude: base.coordinate.latitude + northOf25Meters, longitude: base.coordinate.longitude)
        h.emitFix(moved, on: a)
        await h.advanceAsync(3)
        let afterMove = storedPositions(h, client: "a", key: key)
        #expect(afterMove.count == beforeMove.count + 1)
        let movedEntry = try #require(afterMove.last)
        #expect(movedEntry.sentAt.timeIntervalSince(lastStationary) < 5)
        guard case .fix(let fix) = movedEntry.position.state else {
            Issue.record("the moved position carries no fix")
            return
        }
        #expect(abs(fix.coordinate.latitude - moved.coordinate.latitude) < 1e-6)

        // A pause goes out at once.
        a.engine.setSharing(false, until: nil)
        await h.settleAsync()
        let afterPause = storedPositions(h, client: "a", key: key)
        #expect(afterPause.count == afterMove.count + 1)
        #expect(afterPause.last?.position.state == .paused)

        // Profiles: at start, when the internet became reachable, with the 20th position, and
        // on a name change.
        await h.advanceAsync(10)
        let profiles = storedPackets(h, client: "a", key: key).filter { $0.frame.header.type == .profile }
        #expect(profiles.count == 3)
        a.engine.setDisplayName("Ana Maria")
        await h.settleAsync()
        let names = storedPackets(h, client: "a", key: key).compactMap { entry -> String? in
            if case .profile(let profile) = entry.packet { return profile.name }
            return nil
        }
        #expect(names == ["Ana", "Ana", "Ana", "Ana Maria"])
    }

    // MARK: One way

    @Test func aFrameFromTheInternetIsNeitherSentOverBluetoothNorBridged() async throws {
        let h = EngineHarness()
        let (a, c) = try await makeInternetPair(h)
        let listener = try await h.makeListener("l")
        h.network.connect(c.link, listener.link)
        h.emitFix(h.fix(), on: a)
        await h.settleAsync()
        await h.advanceAsync(12)

        #expect(c.friend(a.memberID)?.source == .internet)
        let link = try #require(c.link.linkIDs(to: listener.link).first)
        let sentByC = c.link.sentGroupFrames(on: link)
        #expect(!sentByC.isEmpty)
        #expect(sentByC.allSatisfy { $0.header.senderID == c.engine.sessionID })
        #expect(storedFrames(h, client: "c").allSatisfy { $0.header.senderID == c.engine.sessionID })
        #expect(c.engine.currentInternetStatus()?.counters.bridged == 0)
    }

    // MARK: Offline

    @Test func offlineTransportLeavesBluetoothWorking() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let b = h.makeNode("b", displayName: "Bogdan", internet: true)
        a.internet?.isOffline = true
        let invite = a.engine.createGroup()
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await b.engine.start()
        h.network.connect(a.link, b.link)
        h.emitFix(h.fix(), on: a)
        await h.settleAsync()
        await h.advanceAsync(30)

        let seen = try #require(b.friend(a.memberID))
        #expect(seen.source == .bluetooth)
        #expect(seen.coordinate != nil)
        #expect(a.engine.currentStatus().internetReachable == false)
        #expect(a.engine.currentStatus().isRunning)
        #expect(a.engine.currentDiagnostics().lastInternetError != nil)
        #expect(a.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix(" internet unreachable") })
        #expect(b.engine.currentStatus().internetReachable)
        #expect(h.internet.allPackets.allSatisfy { $0.client == "b" })
    }

    // MARK: Privacy

    @Test func nothingOnTheInternetCarriesACoordinateANameOrAMemberIDInTheClear() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Anastasia Popescu", internet: true)
        let c = h.makeNode("c", displayName: "Corina Ionescu", internet: true)
        let invite = a.engine.createGroup()
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await c.engine.start()
        let fixA = h.fix(latitude: 44.4267674, longitude: 26.1025384)
        let fixC = h.fix(latitude: 45.7488716, longitude: 21.2086793)
        h.emitFix(fixA, on: a)
        h.emitFix(fixC, on: c)
        await h.settleAsync()
        a.engine.setDisplayName("Anastasia Popescu B")
        await h.advanceAsync(25)
        #expect(c.friend(a.memberID)?.name == "Anastasia Popescu B")

        var needles: [Data] = [
            wireDegrees(44.4267674), wireDegrees(26.1025384),
            wireDegrees(45.7488716), wireDegrees(21.2086793),
            Data("Anastasia Popescu".utf8), Data("Corina Ionescu".utf8)
        ]
        for id in [a.memberID, c.memberID] {
            var bigEndian = id.rawValue.bigEndian
            var littleEndian = id.rawValue.littleEndian
            needles.append(Data(bytes: &bigEndian, count: 8))
            needles.append(Data(bytes: &littleEndian, count: 8))
        }
        let stored = h.internet.allPackets
        #expect(stored.count >= 4)
        for packet in stored {
            for needle in needles {
                #expect(packet.packet.range(of: needle) == nil)
            }
        }
    }

    // MARK: Group changes and stop

    @Test func leavingStopsFetchingANewGroupGetsNoOldPacketsAndStopStopsTheCourier() async throws {
        let h = EngineHarness()
        let (a, d) = try await makeInternetPair(h)
        h.emitFix(h.fix(), on: d)
        await h.advanceAsync(10)
        #expect(a.friend(d.memberID) != nil)
        let client = try #require(a.internet)

        a.engine.leaveGroup()
        await h.settleAsync()
        let fetchesAfterLeave = client.fetchCallCount
        await h.advanceAsync(15)
        #expect(client.fetchCallCount == fetchesAfterLeave)

        let newKey = try #require(a.engine.createGroup().key)
        let newTag = GroupCipher(key: newKey).tag
        await h.settleAsync()
        await h.advanceAsync(15)
        let newFetches = client.fetchCalls.dropFirst(fetchesAfterLeave)
        #expect(!newFetches.isEmpty)
        #expect(newFetches.allSatisfy { $0.group == newTag })
        #expect(a.engine.currentFriends().isEmpty)
        // `d` keeps publishing in the old group; `a` does not see it.
        #expect(storedFrames(h, client: "c").count > 1)
        #expect(a.engine.currentGroupCounters().otherGroup == 0)

        a.engine.stop()
        await h.settleAsync()
        let fetches = client.fetchCallCount
        let publishes = client.publishCallCount
        await h.advanceAsync(15)
        #expect(client.fetchCallCount == fetches)
        #expect(client.publishCallCount == publishes)
    }

    // MARK: Rule 7

    @Test func aPacketOlderThanTenMinutesFromTheInternetIsIgnored() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", internet: true)
        let key = try #require(a.engine.createGroup().key)
        try await a.engine.start()
        await h.settleAsync()

        let friend = FriendID(rawValue: 77)
        let position = GroupPacket.position(PositionPacket(memberID: friend, state: .noFix, battery: 50))
        let old = try sealedFrame(position, key: key, sentAtMillis: h.nowMillis - 601_000)
        a.engine.ingestForTesting(old, source: .internet)
        #expect(a.engine.currentGroupCounters().tooOld == 1)
        #expect(a.friend(friend) == nil)

        let recent = try sealedFrame(position, key: key, sentAtMillis: h.nowMillis - 599_000)
        a.engine.ingestForTesting(recent, source: .bridge)
        #expect(a.friend(friend)?.source == .bridge)

        // Through the internet: a 601 s old packet never reaches the friend list.
        let other = FriendID(rawValue: 78)
        let stale = try sealedFrame(
            .position(PositionPacket(memberID: other, state: .noFix, battery: 50)),
            key: key,
            sentAtMillis: h.nowMillis - 601_000
        )
        try await h.internet.client("rogue").publish(InternetPacket.encode(frame: stale, bridged: false), group: GroupCipher(key: key).tag)
        await h.advanceAsync(5)
        #expect(a.friend(other) == nil)
    }
}

@Suite struct InternetPositionCadenceTests {
    private let start = Date(timeIntervalSince1970: 1_797_076_800)
    private let here = Coordinate(latitude: 44.4267674, longitude: 26.1025384)

    private func fix(_ coordinate: Coordinate) -> PositionPacket.State {
        .fix(PositionPacket.Fix(time: start, coordinate: coordinate, accuracyMeters: 5))
    }

    @Test func firstPositionIsPublished() {
        let cadence = InternetPositionCadence(interval: 20, moveThresholdMeters: 20)
        #expect(cadence.shouldPublish(fix(here), now: start))
        #expect(cadence.shouldPublish(.noFix, now: start))
    }

    @Test func stationaryFixWaitsForTheInterval() {
        var cadence = InternetPositionCadence(interval: 20, moveThresholdMeters: 20)
        cadence.recordPublished(fix(here), at: start)
        #expect(!cadence.shouldPublish(fix(here), now: start + 3))
        #expect(!cadence.shouldPublish(fix(here), now: start + 19.9))
        #expect(cadence.shouldPublish(fix(here), now: start + 20))
        // A wall clock that went back publishes.
        #expect(cadence.shouldPublish(fix(here), now: start - 1))
    }

    @Test func moveOfTheThresholdPublishes() {
        var cadence = InternetPositionCadence(interval: 20, moveThresholdMeters: 20)
        cadence.recordPublished(fix(here), at: start)
        let near = Coordinate(latitude: here.latitude + 15.0 / 111_195.0, longitude: here.longitude)
        let far = Coordinate(latitude: here.latitude + northOf25Meters, longitude: here.longitude)
        #expect(!cadence.shouldPublish(fix(near), now: start + 3))
        #expect(cadence.shouldPublish(fix(far), now: start + 3))
    }

    @Test func stateChangesPublish() {
        var cadence = InternetPositionCadence(interval: 20, moveThresholdMeters: 20)
        cadence.recordPublished(fix(here), at: start)
        #expect(cadence.shouldPublish(.paused, now: start + 1))
        #expect(cadence.shouldPublish(.noFix, now: start + 1))
        cadence.recordPublished(.paused, at: start + 1)
        #expect(!cadence.shouldPublish(.paused, now: start + 2))
        #expect(cadence.shouldPublish(fix(here), now: start + 2))
    }

    @Test func resetPublishesTheNextPosition() {
        var cadence = InternetPositionCadence(interval: 20, moveThresholdMeters: 20)
        cadence.recordPublished(fix(here), at: start)
        cadence.reset()
        #expect(cadence.shouldPublish(fix(here), now: start + 1))
    }
}

@Suite struct FriendTableSourceTests {
    private let me = FriendID(rawValue: 1)
    private let friend = FriendID(rawValue: 2)
    private let now: UInt64 = 1_797_076_800_000

    private var position: GroupPacket {
        .position(PositionPacket(memberID: friend, state: .noFix, battery: 40))
    }

    private var profile: GroupPacket {
        .profile(ProfilePacket(memberID: friend, name: "Ana"))
    }

    private func source(_ table: FriendTable) -> Source? {
        table.states.first?.source
    }

    @Test func aBetterCopyOfTheNewestPacketUpgradesTheSourceOnly() {
        var table = FriendTable()
        _ = table.accept(position, sentAtMillis: now, source: .internet, myID: me, nowMillis: now)
        #expect(source(table) == .internet)
        let copy = table.accept(position, sentAtMillis: now, source: .bridge, myID: me, nowMillis: now)
        #expect(copy == .success(.init(isFirstFromMember: false, nameChanged: false, onlySourceUpgraded: true)))
        #expect(source(table) == .bridge)
        _ = table.accept(position, sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        #expect(source(table) == .bluetooth)
        // Worse copies and repeats are replays.
        #expect(table.accept(position, sentAtMillis: now, source: .internet, myID: me, nowMillis: now) == .failure(.replayed))
        #expect(table.accept(position, sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now) == .failure(.replayed))
        #expect(source(table) == .bluetooth)
    }

    @Test func aCopyOfAnOlderPacketDoesNotChangeTheSource() {
        var table = FriendTable()
        _ = table.accept(position, sentAtMillis: now, source: .internet, myID: me, nowMillis: now)
        _ = table.accept(profile, sentAtMillis: now + 1000, source: .internet, myID: me, nowMillis: now + 1000)
        // The Bluetooth copy of the position is older than the newest packet (the profile).
        #expect(table.accept(position, sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now + 1000) == .failure(.replayed))
        #expect(source(table) == .internet)
    }

    @Test func theNewestAcceptedPacketSetsTheSource() {
        var table = FriendTable()
        _ = table.accept(position, sentAtMillis: now, source: .bluetooth, myID: me, nowMillis: now)
        _ = table.accept(position, sentAtMillis: now + 3000, source: .internet, myID: me, nowMillis: now + 3000)
        #expect(source(table) == .internet)
    }
}
