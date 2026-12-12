import Foundation
import Testing
@testable import FriendFinderKit

/// The owner's requirement (docs/DECISIONS.md 53): while a friend shares and is reachable
/// by any path, the position this phone shows for that friend is refreshed at least once
/// every 15 s, whether the friend moves or stands still. Each test runs one path for
/// several simulated minutes on the manual clock and scheduler, with one friend standing
/// still and one walking, both getting a fix every second (as `CoreLocationSource`, with
/// no distance filter, delivers them), and checks the longest time the observer's view of
/// each friend went without a newer fix.
@Suite(.timeLimit(.minutes(3))) struct EngineRefreshCadenceTests {
    static let requiredRefresh: TimeInterval = 15
    /// The internet path's own bound, below `requiredRefresh` to leave room for latency.
    static let internetRefresh: TimeInterval = 10
    /// Time to let the first position through before the gaps are measured.
    static let warmUp: TimeInterval = 30
    /// The measured period.
    static let period: TimeInterval = 240
    /// About 1 m/s to the north: under the 20 m move threshold between most sends.
    static let walkingDegreesPerSecond = 1.0 / 111_195.0

    @Test func bluetoothDirectRefreshesWithin15Seconds() async throws {
        let h = EngineHarness()
        let (still, walker, observer) = try await makeGroup(h)
        h.network.connect(still.link, observer.link)
        h.network.connect(walker.link, observer.link)
        h.settle()

        let gaps = await measureGaps(h, still: still, walker: walker, observer: observer, async: false)
        expectWithinRequirement(gaps, path: "Bluetooth direct")
        #expect(observer.friend(still.memberID)?.source == .bluetooth)
        #expect(observer.friend(walker.memberID)?.source == .bluetooth)
    }

    @Test func meshRelayOverTwoHopsRefreshesWithin15Seconds() async throws {
        let h = EngineHarness()
        let (still, walker, observer) = try await makeGroup(h)
        // Two phones outside the group relay: still → r1 → r2 → observer, walker → r1.
        let r1 = try await h.makeListener("r1")
        let r2 = try await h.makeListener("r2")
        h.network.connect(still.link, r1.link)
        h.network.connect(walker.link, r1.link)
        h.network.connect(r1.link, r2.link)
        h.network.connect(r2.link, observer.link)
        h.settle()

        let gaps = await measureGaps(h, still: still, walker: walker, observer: observer, async: false)
        expectWithinRequirement(gaps, path: "mesh relay")
        #expect(observer.link.linkIDs(to: still.link).isEmpty)
        #expect(observer.link.linkIDs(to: walker.link).isEmpty)
    }

    /// The internet path keeps a margin: at most 10 s between refreshes with no latency
    /// (publishes 9 s apart, fetches every 5 s), leaving about 5 s of the 15 for the network.
    @Test(arguments: [1.0, 0.99])
    func internetRefreshesWithin10Seconds(wallClockRate: Double) async throws {
        let h = EngineHarness()
        // 0.99: the wall clock runs 1 % slower than the timers, so a tick arrives a little
        // short of a whole number of intervals after the last publish.
        h.wallClockRate = wallClockRate
        let (still, walker, observer) = try await makeGroup(h, sendersHaveInternet: true, observerHasInternet: true)

        let gaps = await measureGaps(h, still: still, walker: walker, observer: observer, async: true)
        expectWithinRequirement(gaps, path: "internet", limit: Self.internetRefresh)
        #expect(observer.friend(still.memberID)?.source == .internet)
        #expect(observer.friend(walker.memberID)?.source == .internet)
        #expect(observer.link.links().isEmpty)
    }

    @Test func bridgeRefreshesWithin15Seconds() async throws {
        let h = EngineHarness()
        let (still, walker, observer) = try await makeGroup(h, sendersHaveInternet: false, observerHasInternet: true)
        // A bridge in another group: it uploads what it hears and shows nothing.
        let bridge = h.makeNode("bridge", displayName: "Bogdan", internet: true)
        _ = bridge.engine.createGroup()
        try await bridge.engine.start()
        h.network.connect(still.link, bridge.link)
        h.network.connect(walker.link, bridge.link)
        await h.settleAsync()

        let gaps = await measureGaps(h, still: still, walker: walker, observer: observer, async: true)
        expectWithinRequirement(gaps, path: "bridge")
        #expect(observer.friend(still.memberID)?.source == .bridge)
        #expect(observer.friend(walker.memberID)?.source == .bridge)
        #expect(observer.link.links().isEmpty)
    }

    // MARK: Helpers

    /// "still" creates the group, "walker" and "observer" join; all three start, unlinked.
    private func makeGroup(
        _ h: EngineHarness,
        sendersHaveInternet: Bool = false,
        observerHasInternet: Bool = false
    ) async throws -> (EngineNode, EngineNode, EngineNode) {
        let still = h.makeNode("still", displayName: "Ana", internet: sendersHaveInternet)
        let walker = h.makeNode("walker", displayName: "Mihai", internet: sendersHaveInternet)
        let observer = h.makeNode("observer", displayName: "Cora", internet: observerHasInternet)
        let invite = still.engine.createGroup()
        try walker.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        try observer.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        for node in [still, walker, observer] {
            try await node.engine.start()
        }
        await h.settleAsync()
        return (still, walker, observer)
    }

    struct Gaps {
        /// Longest time, in seconds, the observer showed the same fix of each friend.
        var still: TimeInterval
        var walker: TimeInterval
        /// Refreshes counted in the measured period.
        var stillRefreshes: Int
        var walkerRefreshes: Int
    }

    /// Runs the warm-up and the measured period in the harness's steps, giving both senders
    /// a fix every whole second, and returns the longest gaps between two refreshes of each
    /// friend on the observer (the end of the period counts as a refresh boundary too).
    private func measureGaps(
        _ h: EngineHarness,
        still: EngineNode,
        walker: EngineNode,
        observer: EngineNode,
        async: Bool
    ) async -> Gaps {
        let base = h.fix()
        let start = h.clock.now()
        var lastFixSecond = -1
        func emitFixesIfDue() {
            let elapsed = h.clock.now().timeIntervalSince(start)
            let second = Int(elapsed.rounded(.down))
            guard second > lastFixSecond else { return }
            lastFixSecond = second
            h.emitFix(h.fix(latitude: base.coordinate.latitude, longitude: base.coordinate.longitude), on: still)
            h.emitFix(h.fix(
                latitude: base.coordinate.latitude + Double(second) * Self.walkingDegreesPerSecond,
                longitude: base.coordinate.longitude
            ), on: walker)
        }

        var lastSeen: [FriendID: Date?] = [:]
        var lastChangeAt: [FriendID: Date] = [:]
        var longest: [FriendID: TimeInterval] = [:]
        var refreshes: [FriendID: Int] = [:]
        let ids = [still.memberID, walker.memberID]
        let measureFrom = start.addingTimeInterval(Self.warmUp)
        let end = measureFrom.addingTimeInterval(Self.period)

        func observe() {
            let now = h.clock.now()
            for id in ids {
                let updatedAt = observer.friend(id)?.updatedAt
                defer { lastSeen[id] = updatedAt }
                guard updatedAt != nil, lastSeen[id] != updatedAt else { continue }
                guard now >= measureFrom else {
                    lastChangeAt[id] = now
                    continue
                }
                let previous = lastChangeAt[id] ?? measureFrom
                longest[id] = max(longest[id] ?? 0, now.timeIntervalSince(previous))
                lastChangeAt[id] = now
                refreshes[id, default: 0] += 1
            }
        }

        emitFixesIfDue()
        if async { await h.settleAsync() } else { h.settle() }
        observe()
        while h.clock.now() < end {
            if async {
                await h.advanceAsync(EngineHarness.step)
            } else {
                h.advance(EngineHarness.step)
            }
            emitFixesIfDue()
            observe()
        }
        for id in ids {
            let previous = lastChangeAt[id] ?? measureFrom
            longest[id] = max(longest[id] ?? 0, end.timeIntervalSince(max(previous, measureFrom)))
        }
        return Gaps(
            still: longest[still.memberID] ?? .infinity,
            walker: longest[walker.memberID] ?? .infinity,
            stillRefreshes: refreshes[still.memberID] ?? 0,
            walkerRefreshes: refreshes[walker.memberID] ?? 0
        )
    }

    private func expectWithinRequirement(_ gaps: Gaps, path: String, limit: TimeInterval = requiredRefresh) {
        #expect(gaps.still <= limit, "\(path): a friend standing still went \(gaps.still) s without a refresh")
        #expect(gaps.walker <= limit, "\(path): a walking friend went \(gaps.walker) s without a refresh")
        let fewest = Int(Self.period / Self.requiredRefresh)
        #expect(gaps.stillRefreshes >= fewest, "\(path): \(gaps.stillRefreshes) refreshes of the friend standing still")
        #expect(gaps.walkerRefreshes >= fewest, "\(path): \(gaps.walkerRefreshes) refreshes of the walking friend")
    }
}
