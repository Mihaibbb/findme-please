import Foundation
import Testing
@testable import FriendFinderKit

/// Crowd density wired into the engine: consent, reports, counts, the crowd stream and the
/// local "phones around" estimate.
@Suite(.timeLimit(.minutes(1))) struct EngineCrowdTests {
    private static func isHex32(_ token: String) -> Bool {
        token.utf8.count == 32 && token.allSatisfy { "0123456789abcdef".contains($0) }
    }

    /// A started node with a crowd service and a fresh fix, settled.
    private func startedCrowdNode(
        _ h: EngineHarness,
        sharing: Bool,
        store: InMemoryGroupStore = InMemoryGroupStore()
    ) async throws -> EngineNode {
        let node = h.makeNode("n", store: store, crowd: true)
        if sharing { node.engine.setCrowdSharing(true) }
        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        return node
    }

    // MARK: Consent

    @Test func aFixLeadsToAReportOnlyWhileSharing() async throws {
        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: true)
        let service = try #require(node.crowd)
        #expect(service.reportCalls.count == 1)
        let report = try #require(service.reportCalls.first?.reports.first)
        #expect(report.cell == CrowdCell.containing(h.fix().coordinate))
        #expect(Self.isHex32(report.token))
        let status = node.engine.currentStatus()
        #expect(status.isCrowdSharing)
        #expect(status.crowdAvailable)
        #expect(node.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix(" crowd sharing on") })

        // About once a minute while the fix stays fresh.
        await h.advanceAsync(55)
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(10)
        #expect(service.reportCalls.count == 2)

        node.engine.setCrowdSharing(false)
        await h.settleAsync()
        #expect(node.engine.currentDiagnostics().recentLog.contains { $0.hasSuffix(" crowd sharing off") })
        for _ in 0..<3 {
            await h.advanceAsync(30)
            h.emitFix(h.fix(), on: node)
        }
        await h.settleAsync()
        #expect(service.reportCalls.count == 2)
        #expect(node.engine.currentStatus().isCrowdSharing == false)
    }

    @Test func withSharingOffCountsAreFetchedButNothingIsReported() async throws {
        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: false)
        await h.advanceAsync(65)
        let service = try #require(node.crowd)
        #expect(service.reportCalls.isEmpty)
        #expect(service.countsCalls.count >= 2)
        #expect(node.engine.currentStatus().isCrowdSharing == false)
    }

    @Test func sharingSurvivesARestartOnTheSameStore() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore()
        let node = h.makeNode("n", store: store, crowd: true)
        node.engine.setCrowdSharing(true)
        #expect(store.stored?.crowdSharing == true)
        node.engine = nil
        h.rebuildEngine(node)
        #expect(node.engine.currentStatus().isCrowdSharing)

        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        #expect(node.crowd?.reportCalls.count == 1)
    }

    @Test func aStoreWrittenBeforeTheCrowdFeatureDecodesWithSharingOff() async throws {
        let old = Data(#"{"displayName":"Ioana","knownFriends":[],"isSharing":true,"wasRunning":false}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: old)
        #expect(decoded.crowdSharing == false)
        #expect(decoded.displayName == "Ioana")

        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: false, store: InMemoryGroupStore(decoded))
        #expect(node.engine.currentStatus().isCrowdSharing == false)
        await h.advanceAsync(10)
        #expect(node.crowd?.reportCalls.isEmpty == true)
    }

    // MARK: Location permission

    @Test func nothingIsReportedWhileLocationIsDeniedAndReportsResumeAfter() async throws {
        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: true)
        let service = try #require(node.crowd)
        #expect(service.reportCalls.count == 1)
        let firstToken = service.reportCalls.first?.reports.first?.token

        node.location.emit(.authorization(.denied))
        h.fence()
        // A stray fix while denied changes nothing either.
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(70)
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(70)
        #expect(service.reportCalls.count == 1)
        #expect(node.engine.currentStatus().isCrowdSharing, "the consent itself is kept")

        node.location.emit(.authorization(.whenInUse))
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        #expect(service.reportCalls.count == 2)
        let newToken = try #require(service.reportCalls.last?.reports.first?.token)
        #expect(newToken != firstToken)
    }

    // MARK: Stream

    @Test func theCrowdStreamYieldsTheCurrentSnapshotThenChangesToEverySubscriber() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", crowd: true)
        let service = try #require(node.crowd)
        let here = CrowdCell.containing(h.fix().coordinate)
        service.countsAnswer = CrowdCounts(
            total: 5,
            cells: [.init(cell: here, count: 3), .init(cell: CrowdCell(row: here.row + 1, col: here.col), count: 2)],
            serverTime: h.clock.now()
        )
        var first = node.engine.crowd.makeAsyncIterator()
        var second = node.engine.crowd.makeAsyncIterator()
        #expect(await first.next() == .empty)
        #expect(await second.next() == .empty)

        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        let fromFirst = try #require(await first.next())
        let fromSecond = try #require(await second.next())
        #expect(fromFirst == fromSecond)
        #expect(fromFirst.total == 5)
        #expect(fromFirst.cells.map(\.cell) == [here, CrowdCell(row: here.row + 1, col: here.col)])
        #expect(fromFirst.cells.first?.level == .packed)

        // A late subscriber starts with the current snapshot.
        var late = node.engine.crowd.makeAsyncIterator()
        #expect(await late.next() == fromFirst)

        node.engine.stop()
        await h.settleAsync()
        #expect(await first.next() == .empty)
    }

    // MARK: Independence

    @Test func crowdWorksWithNoGroupAndSurvivesLeavingAGroup() async throws {
        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: true)
        #expect(node.engine.currentStatus().group == nil)
        let service = try #require(node.crowd)
        #expect(service.reportCalls.count == 1)

        _ = node.engine.createGroup()
        node.engine.leaveGroup()
        #expect(node.engine.currentStatus().isCrowdSharing)
        await h.advanceAsync(30)
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(35)
        #expect(service.reportCalls.count == 2)
    }

    @Test func pausingFriendSharingDoesNotStopCrowdReports() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", crowd: true)
        _ = node.engine.createGroup()
        node.engine.setCrowdSharing(true)
        node.engine.setSharing(false, until: nil)
        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        let service = try #require(node.crowd)
        #expect(service.reportCalls.count == 1)
        await h.advanceAsync(30)
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(35)
        #expect(service.reportCalls.count == 2)
        #expect(node.engine.currentStatus().isSharing == false)

        // And the reverse: turning crowd sharing off leaves position sharing as it was.
        node.engine.setSharing(true, until: nil)
        node.engine.setCrowdSharing(false)
        #expect(node.engine.currentStatus().isSharing)
    }

    // MARK: No service

    @Test func withoutACrowdServiceTheChoiceIsRememberedButNothingIsSent() async throws {
        let h = EngineHarness()
        let store = InMemoryGroupStore()
        let node = h.makeNode("n", store: store, internet: true)
        var stream = node.engine.crowd.makeAsyncIterator()
        #expect(node.engine.currentStatus().crowdAvailable == false)
        node.engine.setCrowdSharing(true)
        #expect(node.engine.currentStatus().isCrowdSharing)
        #expect(store.stored?.crowdSharing == true)
        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(65)
        #expect(await stream.next() == .empty)
        #expect(node.engine.currentCrowdCounters() == nil)
        // In no group, nothing at all goes to the internet.
        #expect(h.internet.allPackets.isEmpty)
    }

    // MARK: Stop

    @Test func stopStopsTheReporterAndNothingIsSentWhileStopped() async throws {
        let h = EngineHarness()
        let node = try await startedCrowdNode(h, sharing: true)
        let service = try #require(node.crowd)
        #expect(service.reportCalls.count == 1)
        #expect(service.countsCalls.count == 1)

        node.engine.stop()
        await h.settleAsync()
        for _ in 0..<4 {
            h.emitFix(h.fix(), on: node)
            await h.advanceAsync(45)
        }
        await h.advanceAsync(20)
        #expect(service.reportCalls.count == 1)
        #expect(service.countsCalls.count == 1)
        #expect(node.engine.currentCrowdCounters() == CrowdReporterCounters(reportsSent: 1, fetchesDone: 1))

        try await node.engine.start()
        await h.settleAsync()
        // The last fix is older than a minute: nothing to report until a fresh one.
        #expect(service.reportCalls.count == 1)
        h.emitFix(h.fix(), on: node)
        await h.settleAsync()
        #expect(service.reportCalls.count == 2)
    }

    @Test func fetchFailuresAreLoggedWithoutACellOrAToken() async throws {
        let h = EngineHarness()
        let node = h.makeNode("n", crowd: true)
        let service = try #require(node.crowd)
        service.isFailing = true
        node.engine.setCrowdSharing(true)
        try await node.engine.start()
        h.emitFix(h.fix(), on: node)
        await h.advanceAsync(35)
        #expect(node.engine.currentCrowdCounters()?.fetchFailures == 2)
        let log = node.engine.currentDiagnostics().recentLog
        let failures = log.filter { $0.contains("crowd fetch failed") }
        // The same failure twice within five minutes is logged once.
        #expect(failures.count == 1)
        #expect(log.contains { $0.contains("crowd report failed") })
        let cell = CrowdCell.containing(h.fix().coordinate).id
        let tokens = service.reportCalls.flatMap(\.reports).map(\.token)
        #expect(!tokens.isEmpty)
        for line in log {
            #expect(!line.contains(cell))
            #expect(!line.contains("failed for"))
            for token in tokens { #expect(!line.contains(token)) }
        }
    }

    // MARK: Privacy

    @Test func nothingGivenToTheCrowdServiceOrTheInternetCarriesACoordinateANameOrAMemberID() async throws {
        let h = EngineHarness()
        let a = h.makeNode("a", displayName: "Anastasia Popescu", internet: true, crowd: true)
        let c = h.makeNode("c", displayName: "Corina Ionescu", internet: true, crowd: true)
        let invite = a.engine.createGroup()
        try c.engine.join(GroupInvite(qrPayload: invite.qrPayload))
        a.engine.setCrowdSharing(true)
        c.engine.setCrowdSharing(true)
        try await a.engine.start()
        try await c.engine.start()
        let fixA = h.fix(latitude: 44.4267674, longitude: 26.1025384)
        let fixC = h.fix(latitude: 45.7488716, longitude: 21.2086793)
        h.emitFix(fixA, on: a)
        h.emitFix(fixC, on: c)
        await h.advanceAsync(25)
        #expect(c.friend(a.memberID) != nil)

        var needles: [Data] = [
            wireDegrees(44.4267674), wireDegrees(26.1025384),
            wireDegrees(45.7488716), wireDegrees(21.2086793),
            Data("Anastasia Popescu".utf8), Data("Corina Ionescu".utf8)
        ]
        var memberHex: [String] = []
        for id in [a.memberID, c.memberID] {
            var bigEndian = id.rawValue.bigEndian
            var littleEndian = id.rawValue.littleEndian
            needles.append(Data(bytes: &bigEndian, count: 8))
            needles.append(Data(bytes: &littleEndian, count: 8))
            memberHex.append(String(format: "%016llx", id.rawValue))
        }

        var crowdData: [String] = []
        for (node, fix) in [(a, fixA), (c, fixC)] {
            let service = try #require(node.crowd)
            let reports = service.reportCalls.flatMap(\.reports)
            #expect(!reports.isEmpty)
            for report in reports {
                // Only the cell index and a random token.
                #expect(report.cell == CrowdCell.containing(fix.coordinate))
                #expect(Self.isHex32(report.token))
                crowdData += [report.cell.id, report.token]
            }
            #expect(!service.countsCalls.isEmpty)
            for call in service.countsCalls {
                #expect(call.cell == CrowdCell.containing(fix.coordinate))
            }
        }
        for text in crowdData {
            for hex in memberHex { #expect(!text.contains(hex)) }
            #expect(!text.contains("Anastasia") && !text.contains("Corina"))
            #expect(!text.contains("44.42") && !text.contains("26.10") && !text.contains("45.74"))
        }
        // The crowd data never goes to the group's channel either.
        let stored = h.internet.allPackets
        #expect(stored.count >= 4)
        for packet in stored {
            for needle in needles + crowdData.map({ Data($0.utf8) }) {
                #expect(packet.packet.range(of: needle) == nil)
            }
        }
    }
}

/// The local estimate of phones running the app nearby.
@Suite(.timeLimit(.minutes(1))) struct EngineNearbyPhoneTests {
    @Test func enginesInDifferentGroupsCountEachOtherButNotThemselves() async throws {
        let h = EngineHarness()
        let nodes = ["a", "b", "c"].map { h.makeNode($0) }
        for node in nodes {
            _ = node.engine.createGroup()
            try await node.engine.start()
            #expect(node.engine.currentStatus().nearbyPhoneCount == 0)
        }
        let (a, b, c) = (nodes[0], nodes[1], nodes[2])
        h.network.connect(a.link, b.link)
        h.network.connect(b.link, c.link)
        h.network.connect(a.link, c.link)
        h.settle()
        h.ticks(3)
        for node in nodes {
            #expect(node.engine.currentStatus().nearbyPhoneCount == 2)
        }

        // c goes away: 30 s later it still counts, a minute after its last frame it does not.
        c.engine.stop()
        h.settle()
        #expect(c.engine.currentStatus().nearbyPhoneCount == 0)
        h.advance(30)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 2)
        // The count is taken on each 3 s tick: 65 s after c's last frame it is gone for sure.
        h.advance(35)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 1)
        #expect(b.engine.currentStatus().nearbyPhoneCount == 1)
    }

    @Test func aPhoneInNoGroupIsCountedFromItsHello() async throws {
        let h = EngineHarness()
        let a = try await h.makeListener("a")
        let b = try await h.makeListener("b")
        h.network.connect(a.link, b.link)
        h.settle()
        h.ticks(1)
        #expect(a.engine.currentStatus().nearbyPhoneCount == 1)
        a.engine.stop()
        #expect(a.engine.currentStatus().nearbyPhoneCount == 0)
    }
}
