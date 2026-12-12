import Foundation
import Testing
@testable import FriendFinderKit

/// A seeded generator, so token bytes and jitter are reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Records what the reporter hands to its snapshot handler.
final class SnapshotRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [CrowdSnapshot] = []

    var snapshots: [CrowdSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ snapshot: CrowdSnapshot) {
        lock.lock()
        stored.append(snapshot)
        lock.unlock()
    }
}

/// One reporter on a manual clock and a manual scheduler that move together, one second at
/// a time, with the reporter left idle after each second.
final class CrowdWorld {
    static let home = Coordinate(latitude: 44.4268, longitude: 26.1025)
    /// About 200 m north of `home`: another cell.
    static let away = Coordinate(latitude: 44.4286, longitude: 26.1025)
    /// About 400 m north of `home`: a third cell.
    static let further = Coordinate(latitude: 44.4304, longitude: 26.1025)

    let clock = ManualWallClock()
    let scheduler = ManualMeshScheduler()
    let service: InMemoryCrowdService
    let reporter: CrowdReporter
    let recorder = SnapshotRecorder()
    let start: Date
    /// While set, every second of `advance` hands the reporter a fresh fix here.
    var tracking: Coordinate?

    init(config: CrowdConfig = .standard, seed: UInt64 = 7) {
        service = InMemoryCrowdService(clock: clock)
        reporter = CrowdReporter(service: service, clock: clock, scheduler: scheduler, config: config, random: SplitMix64(seed: seed))
        start = clock.now()
        let recorder = recorder
        reporter.setSnapshotHandler { recorder.record($0) }
    }

    var now: Date { clock.now() }

    /// Seconds since the world began.
    var elapsed: TimeInterval { now.timeIntervalSince(start) }

    func fix(_ coordinate: Coordinate, accuracy: Double = 10, age: TimeInterval = 0) {
        reporter.update(fix: (coordinate: coordinate, accuracyMeters: accuracy, time: now.addingTimeInterval(-age)))
    }

    /// Fix at `coordinate` now, and keep it fresh while advancing.
    func track(_ coordinate: Coordinate) {
        tracking = coordinate
        fix(coordinate)
    }

    func settle() async {
        await reporter.waitUntilIdle()
    }

    func advance(_ seconds: Int, each: (() -> Void)? = nil) async {
        await settle()
        for _ in 0..<seconds {
            clock.advance(by: 1)
            if let tracking { fix(tracking) }
            each?()
            scheduler.runDue(advancing: 1)
            await settle()
        }
    }

    /// Moves clock and scheduler one second at a time without waiting for service calls
    /// (they may be parked); drains the reporter's queue after each second.
    func step(_ seconds: Int, each: (() -> Void)? = nil) {
        for _ in 0..<seconds {
            clock.advance(by: 1)
            each?()
            scheduler.runDue(advancing: 1)
            _ = reporter.snapshot()
        }
    }

    /// Seconds since the world began of each report call.
    var reportTimes: [TimeInterval] { service.reportCalls.map { $0.at.timeIntervalSince(start) } }
    var countsTimes: [TimeInterval] { service.countsCalls.map { $0.at.timeIntervalSince(start) } }
}

@Suite struct CrowdReporterTests {
    private typealias World = CrowdWorld

    // MARK: Reports

    @Test func noReportWithoutSharing() async {
        let world = World()
        world.reporter.start()
        world.track(World.home)
        await world.advance(300)
        #expect(world.service.reportCalls.isEmpty)
        #expect(world.reporter.currentToken() == nil)
        // Seeing the layer does not require contributing.
        #expect(!world.service.countsCalls.isEmpty)
    }

    @Test func noReportBeforeStart() async {
        let world = World()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(120)
        #expect(world.service.reportCalls.isEmpty)
        #expect(world.service.countsCalls.isEmpty)
        world.reporter.start()
        await world.settle()
        #expect(world.reportTimes == [120])
    }

    @Test func reportCarriesTheCellAndAThirtyTwoHexToken() async throws {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.fix(World.home)
        await world.settle()
        let call = try #require(world.service.reportCalls.first)
        #expect(call.reports.count == 1)
        #expect(call.reports[0].cell == CrowdCell.containing(World.home))
        let token = call.reports[0].token
        #expect(token.count == 32)
        #expect(token.allSatisfy { "0123456789abcdef".contains($0) })
        #expect(token == world.reporter.currentToken())
        #expect(world.reporter.counters().reportsSent == 1)
    }

    @Test func staleFixIsNotReported() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.fix(World.home, age: 61)
        await world.settle()
        #expect(world.service.reportCalls.isEmpty)
        world.fix(World.home, age: 60)
        await world.settle()
        #expect(world.reportTimes == [0])
    }

    @Test func fixGoingStaleStopsReports() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.fix(World.home)
        await world.advance(300)
        // At 60 s the fix is exactly 60 s old; after that it is too old.
        #expect(world.reportTimes == [0, 60])
        world.fix(World.home)
        await world.settle()
        #expect(world.reportTimes == [0, 60, 300])
    }

    @Test func inaccurateFixIsNotReported() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.fix(World.home, accuracy: 100.5)
        world.fix(World.home, accuracy: -1)
        world.fix(World.home, accuracy: 5_000)
        await world.settle()
        #expect(world.service.reportCalls.isEmpty)
        world.fix(World.home, accuracy: 100)
        await world.settle()
        #expect(world.reportTimes == [0])
    }

    @Test func oneReportEverySixtySeconds() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(250)
        #expect(world.reportTimes == [0, 60, 120, 180, 240])
        let tokens = Set(world.service.reportCalls.flatMap { $0.reports.map(\.token) })
        #expect(tokens.count == 1)
    }

    @Test func cellChangeReportsAtOnceButNotWithinFifteenSeconds() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(5)
        world.track(World.away)
        await world.settle()
        #expect(world.reportTimes == [0])
        await world.advance(9)
        #expect(world.reportTimes == [0])
        await world.advance(1)
        #expect(world.reportTimes == [0, 15])
        #expect(world.service.reportCalls.last?.reports.first?.cell == CrowdCell.containing(World.away))
        await world.advance(25)
        world.track(World.further)
        await world.settle()
        #expect(world.reportTimes == [0, 15, 40])
        #expect(world.service.reportCalls.last?.reports.first?.cell == CrowdCell.containing(World.further))
        await world.advance(70)
        #expect(world.reportTimes == [0, 15, 40, 100])
    }

    @Test func movingBackAndForthQuicklyStillWaitsFifteenSeconds() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(1)
        var flip = false
        await world.advance(60) {
            flip.toggle()
            world.track(flip ? World.away : World.home)
        }
        let times = world.reportTimes
        #expect(times.first == 0)
        for (earlier, later) in zip(times, times.dropFirst()) {
            #expect(later - earlier >= 15)
        }
        #expect(times.count >= 4)
    }

    // MARK: Token

    @Test func tokenRotatesEveryTenMinutesWithJitter() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        var changes: [TimeInterval] = []
        var current = world.reporter.currentToken()
        #expect(current != nil)
        await world.advance(3_000) {
            // Read the token of the second just finished, before this second's work runs.
            let token = world.reporter.currentToken()
            if token != current {
                changes.append(world.elapsed - 1)
                current = token
            }
        }
        #expect(changes.count >= 4)
        let lifetimes = zip([0] + changes, changes).map { $1 - $0 }
        for lifetime in lifetimes {
            #expect(lifetime >= 539 && lifetime <= 661)
        }
        // The jitter moves the lifetime around.
        #expect(Set(lifetimes).count > 1)
        #expect(lifetimes.contains { abs($0 - 600) > 1 })
    }

    @Test func reportsUseTheRotatedToken() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(760)
        let tokens = world.service.reportCalls.map { $0.reports[0].token }
        #expect(Set(tokens).count == 2)
        #expect(tokens.last == world.reporter.currentToken())
    }

    @Test func reEnablingSharingPicksANewToken() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.settle()
        let first = world.reporter.currentToken()
        await world.advance(5)
        world.reporter.setSharing(false)
        #expect(world.reporter.currentToken() == nil)
        await world.advance(5)
        world.reporter.setSharing(true)
        let second = world.reporter.currentToken()
        #expect(second != nil && second != first)
        await world.advance(10)
        // The new token reports its cell, but not within 15 s of the last report.
        #expect(world.reportTimes == [0, 15])
        #expect(world.service.reportCalls.last?.reports.first?.token == second)
        // Stopping and starting also picks a new token.
        world.reporter.stop()
        world.reporter.start()
        let third = world.reporter.currentToken()
        #expect(third != nil && third != second)
    }

    // MARK: Sharing off and stop

    @Test func sharingOffStopsReportsAtOnce() async {
        let world = World()
        world.reporter.start()
        world.reporter.setSharing(true)
        world.service.holdsCalls = true
        world.track(World.home)
        await world.service.waitUntilParked(count: 2) // the report and the first fetch
        world.reporter.setSharing(false)
        world.service.holdsCalls = false
        world.service.releaseAll()
        await world.settle()
        // The report in flight was abandoned; none follows.
        #expect(world.reporter.counters().reportsSent == 0)
        await world.advance(300)
        #expect(world.service.reportCalls.count == 1)
        #expect(world.reporter.counters().fetchesDone >= 10)
    }

    @Test func stopStopsEverything() async {
        let world = World()
        world.service.countsAnswer = CrowdCounts(total: 4, cells: [.init(cell: CrowdCell.containing(World.home), count: 4)], serverTime: world.now)
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(90)
        #expect(world.reporter.snapshot() != .empty)
        let reports = world.service.reportCalls.count
        let fetches = world.service.countsCalls.count
        world.reporter.stop()
        #expect(world.scheduler.pendingCount == 0)
        #expect(world.reporter.snapshot() == .empty)
        #expect(world.recorder.snapshots.last == .empty)
        #expect(world.reporter.currentToken() == nil)
        await world.advance(1_200)
        #expect(world.service.reportCalls.count == reports)
        #expect(world.service.countsCalls.count == fetches)
        #expect(world.scheduler.pendingCount == 0)
    }

    // MARK: Counts

    @Test func fetchCoversTheLargestSquareTheBackendAllows() {
        // 40 cells on each side is the backend's upper bound (`GET /v1/crowd/cells`, radius 1...40):
        // about 2 km each way, so the layer reaches the whole venue.
        #expect(CrowdConfig.standard.fetchRadius == 40)
        #expect(CrowdConfig.standard.fetchInterval == 30)
    }

    @Test func fetchesEveryThirtySecondsAroundTheCurrentCell() async {
        let world = World()
        world.reporter.start()
        await world.advance(10)
        #expect(world.service.countsCalls.isEmpty)
        world.fix(World.home, accuracy: 3_000, age: 3_600)
        await world.settle()
        await world.advance(95)
        #expect(world.countsTimes == [10, 40, 70, 100])
        #expect(world.service.countsCalls.allSatisfy { $0.radius == 40 && $0.cell == CrowdCell.containing(World.home) })
        world.fix(World.away)
        await world.advance(30)
        #expect(world.service.countsCalls.last?.cell == CrowdCell.containing(World.away))
        #expect(world.service.reportCalls.isEmpty)
    }

    @Test func fetchesNeverOverlap() async {
        var config = CrowdConfig.standard
        config.requestTimeout = 1_000
        let world = World(config: config)
        world.service.holdsCalls = true
        world.reporter.start()
        world.fix(World.home)
        await world.service.waitUntilParked()
        world.step(100)
        #expect(world.service.countsCalls.count == 1)
        world.service.holdsCalls = false
        world.service.releaseAll()
        await world.settle()
        await world.advance(20)
        #expect(world.countsTimes == [0, 120])
        #expect(world.service.maxConcurrent.counts == 1)
    }

    @Test func reportsNeverOverlap() async {
        var config = CrowdConfig.standard
        config.requestTimeout = 1_000
        let world = World(config: config)
        world.service.holdsCalls = true
        world.reporter.start()
        world.reporter.setSharing(true)
        world.fix(World.home)
        await world.service.waitUntilParked(count: 2)
        world.step(200) { world.fix(World.away) }
        #expect(world.service.reportCalls.count == 1)
        world.service.holdsCalls = false
        world.service.releaseAll()
        await world.settle()
        // The report that was held back goes out once the first one ends.
        #expect(world.service.reportCalls.count == 2)
        #expect(world.service.maxConcurrent.reports == 1)
    }

    @Test func hungCallTimesOutAndLaterAttemptsGoOn() async {
        let world = World()
        world.service.holdsCalls = true
        world.reporter.start()
        world.fix(World.home)
        await world.service.waitUntilParked()
        world.step(20)
        await world.settle()
        #expect(world.reporter.counters().fetchFailures == 1)
        world.service.holdsCalls = false
        await world.advance(10)
        #expect(world.countsTimes == [0, 30])
        #expect(world.reporter.counters().fetchesDone == 1)
        #expect(world.reporter.recentLog().contains("crowd fetch timed out"))
    }

    @Test func snapshotFollowsTheCounts() async {
        let world = World()
        let here = CrowdCell.containing(World.home)
        let there = CrowdCell(row: here.row + 1, col: here.col)
        world.service.countsAnswer = CrowdCounts(
            total: 10,
            cells: [.init(cell: there, count: 2), .init(cell: here, count: 6)],
            serverTime: Date(timeIntervalSince1970: 5)
        )
        world.reporter.start()
        world.fix(World.home)
        await world.settle()
        let expected = CrowdSnapshot(
            cells: [
                CrowdCellState(cell: here, count: 6, total: 10),
                CrowdCellState(cell: there, count: 2, total: 10)
            ],
            total: 10,
            updatedAt: world.now
        )
        #expect(world.reporter.snapshot() == expected)
        #expect(world.recorder.snapshots == [expected])
        #expect(expected.cells.map(\.level) == [.packed, .busy])
    }

    // MARK: Failures

    @Test func failuresAreCountedAndDoNotStopLaterAttempts() async {
        let world = World()
        world.service.isFailing = true
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(120)
        #expect(world.reportTimes == [0, 60, 120])
        #expect(world.countsTimes == [0, 30, 60, 90, 120])
        #expect(world.reporter.counters() == CrowdReporterCounters(reportsSent: 0, reportFailures: 3, fetchesDone: 0, fetchFailures: 5))
        #expect(world.reporter.snapshot() == .empty)
        world.service.isFailing = false
        world.service.countsAnswer = CrowdCounts(total: 3, cells: [.init(cell: CrowdCell.containing(World.home), count: 3)], serverTime: world.now)
        await world.advance(60)
        #expect(world.reporter.counters().reportsSent == 1)
        #expect(world.reporter.counters().fetchesDone == 2)
        #expect(world.reporter.snapshot().total == 3)
    }

    @Test func logsCarryNoCellTokenOrCoordinate() async {
        let world = World()
        world.service.isFailing = true
        world.reporter.start()
        world.reporter.setSharing(true)
        world.track(World.home)
        await world.advance(200)
        world.track(World.away)
        await world.advance(30)
        world.reporter.setSharing(false)
        world.reporter.setSharing(true)
        world.reporter.stop()
        let log = world.reporter.recentLog()
        #expect(log.contains("crowd report failed (LeakyError)"))
        #expect(log.contains("crowd fetch failed (LeakyError)"))
        let tokens = Set(world.service.reportCalls.flatMap { $0.reports.map(\.token) })
        let cells = [CrowdCell.containing(World.home), CrowdCell.containing(World.away)]
        let forbidden = tokens.map { $0 } + cells.flatMap { [$0.id, String($0.row), String($0.col)] } + ["44.4", "26.1"]
        for line in log {
            for secret in forbidden {
                #expect(!line.contains(secret))
            }
        }
    }
}
