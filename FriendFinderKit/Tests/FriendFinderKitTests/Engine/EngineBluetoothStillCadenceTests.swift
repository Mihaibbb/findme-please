import Foundation
import Testing
@testable import FriendFinderKit

/// docs/DECISIONS.md 57: a phone standing still sends its position over Bluetooth every 6 s,
/// a moving one every 3 s. Rounds stay at 3 s: the internet publish and the profile cadence
/// are decided on every round, whether its position goes over Bluetooth or not. The 15 s
/// refresh of a friend standing still on every path is `EngineRefreshCadenceTests`.
@Suite(.timeLimit(.minutes(1))) struct EngineBluetoothStillCadenceTests {
    static let warmUp: TimeInterval = 12
    static let window: TimeInterval = 60
    /// About 1 m/s: a slow walk, under the 20 m internet move threshold between publishes.
    static let walkingMetersPerSecond = 1.0
    static let degreesPerMeter = 1.0 / 111_195.0

    // MARK: Bluetooth cadence

    /// `a` and `b` in one group, linked, both standing still, both sending: `b`'s frames
    /// drive some of `a`'s rounds, as in a real group. 0.99: the wall clock runs 1 % slower
    /// than the timers.
    @Test(arguments: [1.0, 0.99])
    func aPhoneStandingStillSendsOverBluetoothEverySixSeconds(wallClockRate: Double) async throws {
        let h = EngineHarness()
        h.wallClockRate = wallClockRate
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)

        let positions = await bluetoothPositions(h, from: a, others: [b], link: link, metersPerSecond: 0)

        #expect((9...11).contains(positions.count), "\(positions.count) positions over Bluetooth in 60 s")
        for gap in gaps(positions) {
            #expect(gap >= 5.4 && gap <= 6.6, "a Bluetooth gap of \(gap) s while standing still")
        }
        // `b` keeps seeing `a` refreshed: the newest fix is never older than one still interval.
        let seen = try #require(b.friend(a.memberID))
        #expect(seen.source == .bluetooth)
        #expect(try #require(seen.updatedAt).distance(to: h.clock.now()) <= 7)
    }

    @Test func aWalkingPhoneSendsOverBluetoothEveryThreeSeconds() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)

        let positions = await bluetoothPositions(
            h, from: a, others: [b], link: link, metersPerSecond: Self.walkingMetersPerSecond)

        #expect((19...21).contains(positions.count), "\(positions.count) positions over Bluetooth in 60 s")
        for gap in gaps(positions) {
            #expect(gap >= 2.7 && gap <= 3.3, "a Bluetooth gap of \(gap) s while walking")
        }
    }

    /// A round that would skip the Bluetooth send sends when the fix moved 5 m since the
    /// last one sent there; without the move, the same round sends nothing.
    @Test func aMoveOfFiveMetersOnASkippedRoundSendsAtOnce() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let key = try #require(a.engine.currentInvite()?.key)
        let base = h.fix()
        h.emitFix(base, on: a)
        h.advance(10)

        // Standing still: the round 3 s after a Bluetooth send skips it.
        try waitForBluetoothPosition(h, from: a, link: link)
        let afterSend = ownPositions(a, link: link).count
        h.advance(3.25)
        #expect(ownPositions(a, link: link).count == afterSend)

        // The next send comes 6 s after the last; 1 s later the phone has moved 5 m.
        try waitForBluetoothPosition(h, from: a, link: link)
        let lastSend = try #require(ownPositions(a, link: link).last).header.sentAt
        let beforeMove = ownPositions(a, link: link).count
        h.advance(1)
        let moved = h.fix(latitude: base.coordinate.latitude + 5 * Self.degreesPerMeter, longitude: base.coordinate.longitude)
        h.emitFix(moved, on: a)
        h.advance(2.25)

        let after = ownPositions(a, link: link)
        #expect(after.count == beforeMove + 1)
        let sent = try #require(after.last)
        #expect(sent.header.sentAt.timeIntervalSince(lastSend) <= 3.3)
        guard case .fix(let fix) = position(in: sent, key: key)?.state else {
            Issue.record("the position after the move carries no fix")
            return
        }
        #expect(abs(fix.coordinate.latitude - moved.coordinate.latitude) < 1e-6)
    }

    @Test func pauseAndResumeGoOverBluetoothAtOnce() async throws {
        let h = EngineHarness()
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)
        let key = try #require(a.engine.currentInvite()?.key)
        h.emitFix(h.fix(), on: a)
        h.advance(10)
        try waitForBluetoothPosition(h, from: a, link: link)
        let beforePause = ownPositions(a, link: link).count

        h.advance(1)
        a.engine.setSharing(false, until: nil)
        h.settle()
        var sent = ownPositions(a, link: link)
        #expect(sent.count == beforePause + 1)
        #expect(sent.last.flatMap { position(in: $0, key: key) }?.state == .paused)
        #expect(b.friend(a.memberID)?.isPaused == true)

        h.advance(1)
        a.engine.setSharing(true, until: nil)
        h.settle()
        sent = ownPositions(a, link: link)
        #expect(sent.count == beforePause + 2)
        guard case .fix = sent.last.flatMap({ position(in: $0, key: key) })?.state else {
            Issue.record("the position after resuming carries no fix")
            return
        }
        #expect(b.friend(a.memberID)?.isPaused == false)
    }

    // MARK: Internet cadence

    /// Skipping Bluetooth sends changes nothing on the internet: the same publishes as with
    /// a Bluetooth send on every round (7 in 60 s, 9 s apart), standing still or walking.
    /// Every published position goes over Bluetooth too, so a phone standing still with
    /// internet sends there on 2 rounds in 3 (13 or 14 in 60 s), not every second round.
    @Test(arguments: [0.0, walkingMetersPerSecond])
    func internetPublishesKeepTheirCadence(metersPerSecond: Double) async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Ana", internet: true)
        let key = try #require(a.engine.createGroup().key)
        let listener = try await h.makeListener("l")
        try await a.engine.start()
        let link = h.network.connect(a.link, listener.link).onA
        await h.settleAsync()

        let start = h.clock.now()
        let bluetooth = await bluetoothPositions(
            h, from: a, others: [], link: link, metersPerSecond: metersPerSecond, async: true)
        let from = start.addingTimeInterval(Self.warmUp)
        let to = from.addingTimeInterval(Self.window)
        let published = storedPositions(h, client: "a", key: key).filter { $0.sentAt >= from && $0.sentAt < to }

        #expect(published.count == 7, "\(published.count) internet publishes in 60 s")
        for (earlier, later) in zip(published, published.dropFirst()) {
            let gap = later.sentAt.timeIntervalSince(earlier.sentAt)
            #expect(gap >= 7 && gap < 10, "internet publishes \(gap) s apart")
        }
        if metersPerSecond == 0 {
            #expect((13...14).contains(bluetooth.count), "\(bluetooth.count) positions over Bluetooth in 60 s")
        } else {
            #expect(bluetooth.count == 20, "\(bluetooth.count) positions over Bluetooth in 60 s")
        }
        // Every published position went over Bluetooth too.
        let overBluetooth = Set(bluetooth.map(IngressLinkRegistry.messageID(for:)))
        let publishedFrames = storedFrames(h, client: "a").filter {
            $0.header.type == .position && $0.header.sentAt >= from && $0.header.sentAt < to
        }
        #expect(publishedFrames.allSatisfy { overBluetooth.contains(IngressLinkRegistry.messageID(for: $0)) })
    }

    // MARK: Configuration

    @Test func theStillIntervalAndTheMoveThresholdAreClamped() {
        var requested = FriendFinderConfiguration()
        #expect(requested.bluetoothStillSendInterval == 6)
        #expect(requested.bluetoothMoveThresholdMeters == 5)

        requested.bluetoothStillSendInterval = 1
        requested.bluetoothMoveThresholdMeters = -3
        var effective = FriendFinderEngine.effectiveConfiguration(requested)
        #expect(effective.bluetoothStillSendInterval == 3)
        #expect(effective.bluetoothMoveThresholdMeters == 0)

        requested.bluetoothSendInterval = 10
        requested.bluetoothStillSendInterval = .nan
        requested.bluetoothMoveThresholdMeters = .infinity
        effective = FriendFinderEngine.effectiveConfiguration(requested)
        #expect(effective.bluetoothStillSendInterval == 10)
        #expect(effective.bluetoothMoveThresholdMeters == 5)
    }

    /// A still interval equal to the round interval turns the skipping off.
    @Test func aStillIntervalOfOneRoundSendsEveryRound() async throws {
        var configuration = FriendFinderConfiguration()
        configuration.bluetoothStillSendInterval = 3
        let h = EngineHarness(configuration: configuration)
        let (a, b) = try await h.makeGroupPair()
        let link = try #require(a.link.linkIDs(to: b.link).first)

        let positions = await bluetoothPositions(h, from: a, others: [b], link: link, metersPerSecond: 0)

        #expect((19...21).contains(positions.count))
    }

    // MARK: Helpers

    /// `node`'s own position frames sent on `link`, oldest first.
    private func ownPositions(_ node: EngineNode, link: LinkID) -> [MeshFrame] {
        node.link.sentGroupFrames(on: link).filter {
            $0.header.type == .position && $0.header.senderID == node.engine.sessionID
        }
    }

    private func position(in frame: MeshFrame, key: GroupKey) -> PositionPacket? {
        guard case .packet(.position(let position)) = PacketSealer.open(frame, cipher: GroupCipher(key: key)) else {
            return nil
        }
        return position
    }

    private func gaps(_ frames: [MeshFrame]) -> [TimeInterval] {
        zip(frames, frames.dropFirst()).map { $1.header.sentAt.timeIntervalSince($0.header.sentAt) }
    }

    /// Advances in steps until `node` sends a position on `link`.
    private func waitForBluetoothPosition(_ h: EngineHarness, from node: EngineNode, link: LinkID) throws {
        let before = ownPositions(node, link: link).count
        var waited: TimeInterval = 0
        while ownPositions(node, link: link).count == before {
            h.advance(EngineHarness.step)
            waited += EngineHarness.step
            try #require(waited <= 10)
        }
    }

    /// Runs `warmUp` plus `window`, giving `node` a fix every whole second, `metersPerSecond`
    /// north per second, and `others` a fix at the start point; returns `node`'s own
    /// positions sent on `link` during the window.
    private func bluetoothPositions(
        _ h: EngineHarness,
        from node: EngineNode,
        others: [EngineNode],
        link: LinkID,
        metersPerSecond: Double,
        async: Bool = false
    ) async -> [MeshFrame] {
        let base = h.fix()
        let start = h.clock.now()
        let from = start.addingTimeInterval(Self.warmUp)
        let end = from.addingTimeInterval(Self.window)
        var lastFixSecond = -1
        while h.clock.now() < end {
            let second = Int(h.clock.now().timeIntervalSince(start).rounded(.down))
            if second > lastFixSecond {
                lastFixSecond = second
                let north = Double(second) * metersPerSecond * Self.degreesPerMeter
                h.emitFix(h.fix(latitude: base.coordinate.latitude + north, longitude: base.coordinate.longitude), on: node)
                for other in others {
                    h.emitFix(h.fix(latitude: base.coordinate.latitude, longitude: base.coordinate.longitude), on: other)
                }
            }
            if async {
                await h.advanceAsync(EngineHarness.step)
            } else {
                h.advance(EngineHarness.step)
            }
        }
        return ownPositions(node, link: link).filter { $0.header.sentAt >= from && $0.header.sentAt < end }
    }
}

extension FriendFinderConfiguration {
    /// The defaults with a still interval of one round: Bluetooth gets every round.
    static var everyRoundOverBluetooth: FriendFinderConfiguration {
        var configuration = FriendFinderConfiguration()
        configuration.bluetoothStillSendInterval = configuration.bluetoothSendInterval
        return configuration
    }
}
