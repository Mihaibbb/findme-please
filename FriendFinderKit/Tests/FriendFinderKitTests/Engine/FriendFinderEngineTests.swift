import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct EngineExchangeTests {
    // 1
    @Test func twoMembersSeeEachOther() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", battery: 87)
        let b = h.makeNode("b", displayName: "Bogdan", battery: 55)
        let invite = a.engine.createGroup()
        #expect(invite.inviterName == "Ana")
        try b.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try await a.engine.start()
        try await b.engine.start()

        let fixA = h.fix(latitude: 44.4267674, longitude: 26.1025384, accuracy: 12)
        let fixB = h.fix(latitude: -33.8567844, longitude: -151.2152967, accuracy: 300)
        h.emitFix(fixA, on: a)
        h.emitFix(fixB, on: b)
        h.network.connect(a.link, b.link)
        h.settle()
        h.ticks(2)

        let seenByB = try #require(b.friend(a.memberID))
        #expect(seenByB.name == "Ana")
        #expect(abs(seenByB.coordinate!.latitude - 44.4267674) < 1e-6)
        #expect(abs(seenByB.coordinate!.longitude - 26.1025384) < 1e-6)
        #expect(seenByB.accuracyMeters == 12)
        #expect(seenByB.battery == 87)
        #expect(seenByB.source == .bluetooth)
        #expect(seenByB.updatedAt == fixA.timestamp)
        #expect(seenByB.isPaused == false)

        let seenByA = try #require(a.friend(b.memberID))
        #expect(seenByA.name == "Bogdan")
        #expect(abs(seenByA.coordinate!.latitude - -33.8567844) < 1e-6)
        #expect(abs(seenByA.coordinate!.longitude - -151.2152967) < 1e-6)
        #expect(seenByA.accuracyMeters == 254) // clamped
        #expect(seenByA.battery == 55)
        #expect(seenByA.source == .bluetooth)
        #expect(seenByA.updatedAt == fixB.timestamp)

        #expect(a.engine.currentFriends().count == 1)
        #expect(b.engine.currentFriends().count == 1)
        #expect(a.engine.currentStatus().group?.tag == b.engine.currentStatus().group?.tag)
        #expect(a.memberID != b.memberID)
    }

    // 2
    @Test func stationaryPhoneKeepsBeingAccepted() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let fix = h.fix()
        h.emitFix(fix, on: a)
        h.network.connect(a.link, b.link)
        h.settle()
        let before = b.engine.currentGroupCounters()

        h.ticks(10)

        let after = b.engine.currentGroupCounters()
        // Standing still, `a` sends over Bluetooth on every second round (docs/DECISIONS.md 57).
        #expect(after.accepted - before.accepted == 5)
        #expect(after.replayed == 0)
        let friend = try #require(b.friend(a.memberID))
        #expect(friend.updatedAt == fix.timestamp)
        #expect(abs(friend.coordinate!.latitude - fix.coordinate.latitude) < 1e-6)
    }

    // 3
    @Test func memberSeesMemberThroughAPhoneOfAnotherGroup() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let x = h.makeNode("x", displayName: "Xenia")
        _ = x.engine.createGroup()
        try await x.engine.start()
        h.emitFix(h.fix(), on: a)
        h.emitFix(h.fix(latitude: 44.43, longitude: 26.11), on: b)
        h.network.connect(a.link, x.link)
        h.network.connect(x.link, b.link)
        h.settle()
        h.ticks(2)

        let seenByB = try #require(b.friend(a.memberID))
        #expect(seenByB.name == "Ana")
        #expect(abs(seenByB.coordinate!.latitude - 44.4267674) < 1e-6)
        #expect(a.friend(b.memberID)?.name == "Bogdan")
        #expect(x.engine.currentFriends().isEmpty)
        #expect(x.engine.currentGroupCounters().otherGroup > 0)
        #expect(x.engine.currentDiagnostics().framesRelayed > 0)
        // No direct link between a and b.
        #expect(a.link.linkIDs(to: b.link).isEmpty)
    }

    // 4
    @Test func newLinkGetsPositionAndProfileBeforeAnyTick() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        h.emitFix(h.fix(), on: a)
        let link = h.network.connect(a.link, b.link)
        h.settle()

        #expect(h.scheduler.now == 0) // no time has passed: no tick ran
        let types = a.link.sentGroupFrames(on: link.onA).map(\.header.type)
        #expect(types == [.position, .profile])
        let friend = try #require(b.friend(a.memberID))
        #expect(friend.name == "Ana")
        #expect(friend.coordinate != nil)
    }

    @Test func profileGoesOutWithEveryTwentiethPosition() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let catchUp = a.link.sentGroupFrames(on: link).count

        h.ticks(40)

        let frames = a.link.sentGroupFrames(on: link).dropFirst(catchUp)
        // `a` stands still (no fix): its position goes over Bluetooth on every second round,
        // while the profile still follows the rounds, every 20th (docs/DECISIONS.md 57).
        #expect(frames.filter { $0.header.type == .position }.count == 20)
        #expect(frames.filter { $0.header.type == .profile }.count == 2)
    }

    // 9
    @Test func friendWithoutFixAppearsThenGetsCoordinate() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        let before = try #require(b.friend(a.memberID))
        #expect(before.name == "Ana")
        #expect(before.coordinate == nil)
        #expect(before.updatedAt == nil)
        #expect(before.isPaused == false)

        let fix = h.fix()
        h.emitFix(fix, on: a)
        h.ticks(1)
        let after = try #require(b.friend(a.memberID))
        #expect(after.coordinate != nil)
        #expect(after.updatedAt == fix.timestamp)
    }

    // 10
    @Test func pauseHidesCoordinateUntilResumeTime() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        h.ticks(1)
        #expect(b.friend(a.memberID)?.coordinate != nil)

        let resumeAt = h.clock.now().addingTimeInterval(30)
        a.engine.setSharing(false, until: resumeAt)
        #expect(a.engine.currentStatus().isSharing == false)
        #expect(a.engine.currentStatus().sharingResumesAt == resumeAt)
        h.ticks(1)
        let paused = try #require(b.friend(a.memberID))
        #expect(paused.isPaused)
        #expect(paused.coordinate == nil)

        h.ticks(8) // 27 s after pausing, 3 s before the resume time: still paused
        #expect(b.friend(a.memberID)?.isPaused == true)
        h.ticks(2) // passes the resume time, then a tick
        let resumed = try #require(b.friend(a.memberID))
        #expect(resumed.isPaused == false)
        #expect(resumed.coordinate != nil)
        #expect(a.engine.currentStatus().isSharing)
        #expect(a.engine.currentStatus().sharingResumesAt == nil)
        #expect(a.store.stored?.isSharing == true)
    }

    @Test func sharingOnResumesImmediately() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        a.engine.setSharing(false, until: nil)
        h.ticks(1)
        #expect(b.friend(a.memberID)?.isPaused == true)
        a.engine.setSharing(true, until: nil)
        h.settle()
        #expect(b.friend(a.memberID)?.coordinate != nil)
    }

    // 11
    @Test func renamePropagatesAndPersists() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        a.engine.setDisplayName("Ana Maria")
        h.settle()
        // Before any tick: only the immediate profile can carry it.
        #expect(b.friend(a.memberID)?.name == "Ana Maria")
        h.ticks(20)
        #expect(b.friend(a.memberID)?.name == "Ana Maria")
        #expect(a.store.stored?.displayName == "Ana Maria")
        #expect(a.engine.currentStatus().displayName == "Ana Maria")
        #expect(b.store.stored?.knownFriends == [PersistedState.KnownFriend(memberID: a.memberID.rawValue, name: "Ana Maria")])
    }

    // 12
    @Test func leaveGroupClearsStateAndStopsUpdates() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        h.ticks(1)
        let leaverID = a.memberID
        #expect(a.engine.currentFriends().count == 1)

        a.engine.leaveGroup()
        #expect(a.engine.currentFriends().isEmpty)
        #expect(a.engine.currentStatus().group == nil)
        #expect(a.engine.currentInvite() == nil)
        #expect(a.store.stored?.group == nil)
        #expect(a.store.stored?.knownFriends.isEmpty == true)

        let acceptedBefore = b.engine.currentGroupCounters().accepted
        let seenBefore = b.friend(leaverID)
        h.emitFix(h.fix(latitude: 45, longitude: 25), on: a)
        h.ticks(5)
        #expect(b.engine.currentGroupCounters().accepted == acceptedBefore)
        #expect(b.friend(leaverID) == seenBefore)
        // The leaver still relays and still hears b, as a phone outside the group.
        #expect(a.engine.currentGroupCounters().otherGroup > 0)
        #expect(a.engine.currentFriends().isEmpty)
    }

    @Test func createOrJoinReplacesGroupAndClearsFriends() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        let oldTag = b.engine.currentStatus().group?.tag
        let oldID = b.memberID
        #expect(b.engine.currentFriends().count == 1)

        let invite = b.engine.createGroup()
        #expect(b.engine.currentFriends().isEmpty)
        #expect(b.engine.currentStatus().group?.tag != oldTag)
        #expect(b.memberID != oldID)
        #expect(b.engine.currentInvite()?.qrPayload == invite.qrPayload)

        try a.engine.join(invite)
        #expect(a.engine.currentFriends().isEmpty)
        #expect(a.store.stored?.group?.inviterName == "Bogdan")
        h.settle()
        // Already linked: a announced itself on joining, so b knows its name before any tick.
        #expect(b.friend(a.memberID)?.name == "Ana")
        h.ticks(1)
        #expect(a.friend(b.memberID)?.isPaused == false)
        #expect(b.friend(a.memberID) != nil)
        // b announced before a joined: its name reaches a with the regular profile cadence.
        h.ticks(20)
        #expect(a.friend(b.memberID)?.name == "Bogdan")
        #expect(b.friend(a.memberID)?.name == "Ana")
    }
}

@Suite struct EngineAcceptanceTests {
    /// `a` and `b` in one group, not linked; `a` linked to a listener `r` so its frames can be captured.
    private func capturingSetup() async throws -> (EngineHarness, EngineNode, EngineNode, LinkID) {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let r = try await h.makeListener("r")
        let link = h.network.connect(a.link, r.link)
        h.settle()
        return (h, a, b, link.onA)
    }

    // 5a
    @Test func replayedFrameIsIgnored() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        h.ticks(1)
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let captured = try #require(a.link.sentGroupFrames(on: link).last { $0.header.type == .position })
        h.advance(10)
        let before = b.engine.currentGroupCounters()
        let friendBefore = b.friend(a.memberID)

        b.engine.ingestForTesting(captured)

        #expect(b.engine.currentGroupCounters().replayed == before.replayed + 1)
        #expect(b.engine.currentGroupCounters().accepted == before.accepted)
        #expect(b.friend(a.memberID) == friendBefore)
    }

    // 5b
    @Test func olderFrameAfterNewerIsIgnored() async throws {
        let (h, a, b, link) = try await capturingSetup()
        h.emitFix(h.fix(latitude: 44.1, longitude: 26.1), on: a)
        h.ticks(1)
        h.emitFix(h.fix(latitude: 44.2, longitude: 26.2), on: a)
        h.ticks(1)
        let positions = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }
        let older = positions[positions.count - 2]
        let newer = positions[positions.count - 1]
        #expect(older.header.sentAtMillis < newer.header.sentAtMillis)

        b.engine.ingestForTesting(newer)
        b.engine.ingestForTesting(older)

        let counters = b.engine.currentGroupCounters()
        #expect(counters.accepted == 1)
        #expect(counters.replayed == 1)
        #expect(abs(b.friend(a.memberID)!.coordinate!.latitude - 44.2) < 1e-6)
    }

    // 5c
    @Test func positionAndProfileWithSameSentAtAreBothAccepted() async throws {
        let (h, a, b, link) = try await capturingSetup()
        _ = h
        // The catch-up after hello: a position and a profile built at the same instant.
        let frames = a.link.sentGroupFrames(on: link)
        let position = try #require(frames.first { $0.header.type == .position })
        let profile = try #require(frames.first { $0.header.type == .profile })
        #expect(position.header.sentAtMillis == profile.header.sentAtMillis)

        b.engine.ingestForTesting(position)
        b.engine.ingestForTesting(profile)

        #expect(b.engine.currentGroupCounters().accepted == 2)
        #expect(b.engine.currentGroupCounters().replayed == 0)
        #expect(b.friend(a.memberID)?.name == "Ana")
    }

    // 6
    @Test func frameFromTheFutureIsIgnoredAtGroupLevel() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let key = try #require(a.engine.currentInvite()?.key)
        let member = FriendID(rawValue: 0x0102_0304_0506_0708)
        let fix = PositionPacket.Fix(time: h.clock.now(), coordinate: Coordinate(latitude: 44.5, longitude: 26.5), accuracyMeters: 5)
        let packet = GroupPacket.position(PositionPacket(memberID: member, state: .fix(fix), battery: 50))

        b.engine.ingestForTesting(try sealedFrame(packet, key: key, sentAtMillis: h.nowMillis + 121_000))
        #expect(b.engine.currentGroupCounters().fromTheFuture == 1)
        #expect(b.engine.currentFriends().isEmpty)

        b.engine.ingestForTesting(try sealedFrame(packet, key: key, sentAtMillis: h.nowMillis + 119_000))
        #expect(b.engine.currentGroupCounters().accepted == 1)
        #expect(b.friend(member)?.battery == 50)
    }

    @Test func ownPacketsAreIgnored() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair(connect: false)
        let key = try #require(a.engine.currentInvite()?.key)
        let packet = GroupPacket.profile(ProfilePacket(memberID: a.memberID, name: "Impostor"))
        a.engine.ingestForTesting(try sealedFrame(packet, key: key, sentAtMillis: h.nowMillis))
        #expect(a.engine.currentGroupCounters().ownPackets == 1)
        #expect(a.engine.currentFriends().isEmpty)
    }

    // 7
    @Test func tamperedFrameIsIgnoredAndCounted() async throws {
        let (h, a, b, link) = try await capturingSetup()
        h.emitFix(h.fix(latitude: 44.1, longitude: 26.1), on: a)
        h.ticks(1)
        h.emitFix(h.fix(latitude: 44.2, longitude: 26.2), on: a)
        h.ticks(1)
        let positions = a.link.sentGroupFrames(on: link).filter { $0.header.type == .position }
        b.engine.ingestForTesting(positions[positions.count - 2])
        let friendBefore = try #require(b.friend(a.memberID))

        // Flip one bit inside the ciphertext and send the bytes to b over a raw link.
        var tampered = positions[positions.count - 1]
        let index = tampered.payload.startIndex + GroupTag.byteCount + 12 + 3
        tampered.payload[index] ^= 0x01
        let raw = h.network.makeNode(name: "t")
        raw.setEventHandler { _ in }
        raw.start()
        let rawLink = h.network.connect(raw, b.link)
        h.settle()
        raw.send(tampered.encoded(), to: .only(rawLink.onA))
        h.settle()

        let counters = b.engine.currentGroupCounters()
        #expect(counters.decryptFailures == 1)
        #expect(counters.accepted == 1)
        #expect(b.friend(a.memberID) == friendBefore)
        #expect(b.engine.currentDiagnostics().recentLog.isEmpty == false)
        h.ticks(1)
        #expect(b.engine.currentDiagnostics().recentLog.contains { $0.contains("failed to decrypt") })

        // The untouched frame still opens.
        raw.send(positions[positions.count - 1].encoded(), to: .only(rawLink.onA))
        h.settle()
        #expect(b.engine.currentGroupCounters().accepted == 2)
    }

    // 8
    @Test func nothingReadableOnTheWire() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        let fix = h.fix(latitude: 44.4267674, longitude: 26.1025384)
        h.emitFix(fix, on: a)
        let link = h.network.connect(a.link, b.link)
        h.settle()
        h.ticks(20)

        let frames = a.link.sentFrames(on: link.onA)
        #expect(frames.count > 10)
        #expect(b.friend(a.memberID)?.name == "Ana") // the frames do carry it, encrypted
        let secrets: [(String, Data)] = [
            ("latitude", wireDegrees(fix.coordinate.latitude)),
            ("longitude", wireDegrees(fix.coordinate.longitude)),
            ("name", Data("Ana".utf8)),
            ("member ID", a.memberID.bytes),
        ]
        for frame in frames {
            for (label, secret) in secrets {
                #expect(frame.range(of: secret) == nil, "\(label) found in a frame")
            }
        }
    }
}

@Suite struct EngineLifecycleTests {
    // 13
    @Test func relaunchRestoresGroupAndRunningState() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        h.ticks(1)
        let tag = b.engine.currentStatus().group?.tag
        let memberID = b.memberID
        #expect(b.store.stored?.wasRunning == true)

        weak var first: FriendFinderEngine? = b.engine
        b.engine = nil
        #expect(first == nil)
        let startsBefore = b.location.startCount

        h.rebuildEngine(b)
        let status = b.engine.currentStatus()
        #expect(status.isRunning) // without start()
        #expect(status.group?.tag == tag)
        #expect(status.group?.myID == memberID)
        #expect(status.displayName == "Bogdan")
        #expect(b.location.startCount == startsBefore + 1)
        #expect(b.location.requestAuthorizationCount == 1) // only the first start() asked
        let restored = try #require(b.friend(a.memberID))
        #expect(restored.name == "Ana")
        #expect(restored.coordinate == nil)

        // The restored engine works: reconnect and hear a again.
        h.network.connect(a.link, b.link)
        h.settle()
        h.emitFix(h.fix(), on: a)
        h.ticks(1)
        #expect(b.friend(a.memberID)?.coordinate != nil)

        // After stop(), a relaunch does not start anything.
        b.engine.stop()
        #expect(b.store.stored?.wasRunning == false)
        b.engine = nil
        h.rebuildEngine(b)
        #expect(b.engine.currentStatus().isRunning == false)
        #expect(b.engine.currentStatus().group?.myID == memberID)
    }

    @Test func relaunchWithoutGroupDoesNotStart() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore(PersistedState(displayName: "Solo", wasRunning: true))
        let node = h.makeNode("solo", store: store)
        #expect(node.engine.currentStatus().isRunning == false)
        #expect(node.location.startCount == 0)
    }

    // 14
    @Test func startRefusesDeniedLocation() async throws {
        let h = EngineHarness()
        for authorization in [LocationAuthorization.denied, .restricted] {
            let node = h.makeNode("n-\(authorization)", authorization: authorization)
            await #expect(throws: FriendFinderError.locationUnauthorized) {
                try await node.engine.start()
            }
            #expect(node.engine.currentStatus().isRunning == false)
            #expect(node.engine.currentStatus().location == .denied)
            #expect(node.location.requestAuthorizationCount == 1)
        }
    }

    /// Only when the refusal is already known; see `bluetoothRefusalLearnedAfterStartShowsInStatus`.
    @Test func startRefusesBluetoothAlreadyKnownUnauthorized() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n")
        node.link.setAvailability(.unauthorized)
        await #expect(throws: FriendFinderError.bluetoothUnauthorized) {
            try await node.engine.start()
        }
        #expect(node.engine.currentStatus().isRunning == false)
        #expect(node.engine.currentStatus().bluetooth == .unauthorized)
    }

    @Test func startSucceedsWithoutGroupAndDoesNotWaitForPrompts() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", authorization: .notDetermined)
        try await node.engine.start()
        h.settle()
        let status = node.engine.currentStatus()
        #expect(status.isRunning)
        #expect(status.group == nil)
        #expect(status.bluetooth == .ready)
        #expect(node.location.requestAuthorizationCount == 1)
        #expect(node.location.startCount == 1)
        #expect(node.store.stored?.wasRunning == true)
    }

    // 15
    @Test func statusFollowsAvailabilityAuthorizationAndLinks() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        #expect(a.engine.currentStatus().bluetooth == .ready)
        #expect(a.engine.currentStatus().location == .whenInUse)
        #expect(a.engine.currentStatus().nearbyLinkCount == 1)
        #expect(a.engine.currentStatus().internetReachable == false)

        let c = h.makeNode("c")
        try await c.engine.start()
        h.network.connect(a.link, c.link)
        h.settle()
        #expect(a.engine.currentStatus().nearbyLinkCount == 2)
        h.network.disconnect(a.link, b.link)
        h.settle()
        #expect(a.engine.currentStatus().nearbyLinkCount == 1)

        a.link.setAvailability(.poweredOff)
        h.settle()
        #expect(a.engine.currentStatus().bluetooth == .poweredOff)
        a.link.setAvailability(.ready)
        h.settle()
        #expect(a.engine.currentStatus().bluetooth == .ready)

        a.location.emit(.authorization(.restricted))
        h.fence()
        #expect(a.engine.currentStatus().location == .denied)
        a.location.emit(.authorization(.always))
        h.fence()
        #expect(a.engine.currentStatus().location == .always)
    }

    @Test func selfStateFollowsLocation() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n")
        try await node.engine.start()
        let fix = h.fix(accuracy: 7)
        h.emitFix(fix, on: node)
        node.location.emit(.heading(90))
        h.fence()
        let me = node.engine.currentSelf()
        #expect(me.coordinate == fix.coordinate)
        #expect(me.accuracyMeters == 7)
        #expect(me.headingDegrees == 90)
        #expect(me.updatedAt == fix.timestamp)
    }

    // 18
    @Test func stopThenStartWorksAndNothingIsSentWhileStopped() async throws {
        // A Bluetooth send on every round, as for a moving phone (docs/DECISIONS.md 57):
        // this test is about when rounds run.
        let h = EngineHarness(configuration: .everyRoundOverBluetooth)
        let (a, b) = try await h.makeGroupPair()
        h.emitFix(h.fix(), on: a)
        h.ticks(1)

        a.engine.stop()
        h.settle()
        #expect(a.engine.currentStatus().isRunning == false)
        #expect(a.location.stopCount == 1)
        let sentWhileStopped = a.link.totalSentCount
        let acceptedByB = b.engine.currentGroupCounters().accepted
        h.ticks(5)
        #expect(a.link.totalSentCount == sentWhileStopped)
        #expect(b.engine.currentGroupCounters().accepted == acceptedByB)

        try await a.engine.start()
        h.network.connect(a.link, b.link)
        h.settle()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let afterCatchUp = a.link.sentGroupFrames(on: link).count
        h.ticks(3)
        // One position per tick: the old run's tick is gone.
        #expect(a.link.sentGroupFrames(on: link).count - afterCatchUp == 3)
        #expect(b.engine.currentGroupCounters().accepted > acceptedByB)
        #expect(a.engine.currentStatus().isRunning)
    }

    @Test func noFramesWithoutGroup() async throws {
        let h = EngineHarness()
        let a = try await h.makeListener("a")
        let b = try await h.makeListener("b")
        let link = h.network.connect(a.link, b.link)
        h.settle()
        h.ticks(3)
        #expect(a.link.sentGroupFrames(on: link.onA).isEmpty)
        #expect(a.link.sentHellos(on: link.onA).count == 1)
    }

    // 19
    @Test func persistedStateRoundTrips() throws {
        let state = PersistedState(
            displayName: "Ioana",
            group: PersistedState.Group(key: Data(0..<32), memberID: 0x0102_0304_0506_0708, inviterName: "Ana"),
            knownFriends: [PersistedState.KnownFriend(memberID: 42, name: "Bogdan"), PersistedState.KnownFriend(memberID: .max, name: "Ă")],
            isSharing: false,
            sharingFlipsAt: Date(timeIntervalSince1970: 1_797_076_800.5),
            wasRunning: true
        )
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(PersistedState.self, from: data) == state)

        let empty = PersistedState()
        #expect(try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(empty)) == empty)
    }
}

@Suite struct EngineOutputTests {
    // 16
    @Test func concurrentFriendSubscribersEachGetCurrentValueAndChanges() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair(connect: false)
        var first = a.engine.friends.makeAsyncIterator()
        var second = a.engine.friends.makeAsyncIterator()
        #expect(await first.next() == [])
        #expect(await second.next() == [])

        // A subscriber that reads once and goes away.
        do {
            var gone = a.engine.friends.makeAsyncIterator()
            #expect(await gone.next() == [])
        }

        h.emitFix(h.fix(), on: b)
        h.network.connect(a.link, b.link)
        h.settle()

        let latest = a.engine.currentFriends()
        #expect(latest.count == 1)
        #expect(await first.next() == latest)
        #expect(await second.next() == latest)

        // A late subscriber starts with the current value.
        var late = a.engine.friends.makeAsyncIterator()
        #expect(await late.next() == latest)
    }

    @Test func streamsReplayCurrentValueAndFinishWithEngine() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", displayName: "Ioana")
        var status = node.engine.status.makeAsyncIterator()
        var me = node.engine.me.makeAsyncIterator()
        var diagnostics = node.engine.diagnostics.makeAsyncIterator()
        var events = node.engine.events.makeAsyncIterator()
        #expect(await status.next()?.displayName == "Ioana")
        #expect(await me.next() == SelfState())
        #expect(await diagnostics.next() != nil)

        try await node.engine.start()
        h.settle()
        #expect(await status.next()?.isRunning == true)

        node.engine = nil
        // Each stream may still hold its newest buffered value, then it ends.
        #expect(await status.next() == nil)
        #expect(await me.next() == nil)
        var buffered = 0
        while await diagnostics.next() != nil { buffered += 1 }
        #expect(buffered <= 1)
        #expect(await events.next() == nil)
    }

    // 17
    @Test func diagnosticsMoveAndLogStaysPrivate() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let fix = h.fix(latitude: 44.4267674, longitude: 26.1025384)
        h.emitFix(fix, on: a)
        h.emitFix(h.fix(latitude: 44.4267674, longitude: 26.1025384), on: b)
        h.ticks(3)

        let diagnostics = a.engine.currentDiagnostics()
        #expect(diagnostics.framesSent > 3)
        #expect(diagnostics.framesReceived > 3)
        #expect(diagnostics.lastBluetoothFrameAt != nil)
        #expect(diagnostics.links.count == 1)
        #expect(diagnostics.links.first?.neighbourSession == b.engine.sessionID.description)
        #expect(diagnostics.recentLog.contains { $0.contains("group created") })
        #expect(diagnostics.recentLog.contains { $0.contains("neighbour ready") })
        #expect(diagnostics.recentLog.contains { $0.contains("first packet from a group member") })

        let forbidden = ["4426767", "44.426", "1025384", "26.102", "Ana", "Bogdan"]
        for engine in [a.engine!, b.engine!] {
            for line in engine.currentDiagnostics().recentLog {
                for text in forbidden {
                    #expect(!line.contains(text), "log line leaks \(text)")
                }
            }
        }

        // The log keeps the newest 200 lines.
        for index in 0..<250 {
            a.engine.setSharing(index % 2 == 1, until: nil)
        }
        h.ticks(1)
        let log = a.engine.currentDiagnostics().recentLog
        #expect(log.count == 200)
        #expect(log.last?.contains("sharing") == true)
    }

    @Test func eventsStreamHasNoCurrentValue() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n")
        let stream = node.engine.events
        node.engine = nil
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next() == nil)
    }

    @Test func unimplementedCallsDoNothing() async throws {
        let h = EngineHarness()
        let (a, _) = try await h.makeGroupPair()
        let sent = a.link.totalSentCount
        a.engine.setMeetingPoint(Coordinate(latitude: 1, longitude: 2))
        await a.engine.sendSOS()
        h.settle()
        #expect(a.link.totalSentCount == sent)
    }
}
