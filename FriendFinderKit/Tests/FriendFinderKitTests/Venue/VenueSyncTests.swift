import Foundation
import Testing
@testable import FriendFinderKit

/// Records what `VenueSync` hands to its handlers.
final class VenueRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshotsValue: [PlacesSnapshot] = []
    private var partsValue: [[[Data]]] = []

    var snapshots: [PlacesSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        return snapshotsValue
    }

    var parts: [[[Data]]] {
        lock.lock()
        defer { lock.unlock() }
        return partsValue
    }

    func record(_ snapshot: PlacesSnapshot) {
        lock.lock()
        snapshotsValue.append(snapshot)
        lock.unlock()
    }

    func record(_ parts: [[Data]]) {
        lock.lock()
        partsValue.append(parts)
        lock.unlock()
    }
}

/// One `VenueSync` on a manual clock and a manual scheduler that move together, one second
/// at a time, with the sync left idle after each second.
final class VenueWorld {
    static let here = Coordinate(latitude: 44.4268, longitude: 26.1025)
    static let token = String(repeating: "ab", count: 32)

    let clock = ManualWallClock()
    let scheduler = ManualMeshScheduler()
    let service: InMemoryVenueService
    let sync: VenueSync
    let recorder = VenueRecorder()
    let start: Date

    init(config: VenueSyncConfig = .standard, seed: UInt64 = 11) {
        service = InMemoryVenueService(clock: clock)
        sync = VenueSync(service: service, clock: clock, scheduler: scheduler, config: config, random: SplitMix64(seed: seed))
        start = clock.now()
        let recorder = recorder
        sync.setPlacesHandler { recorder.record($0) }
        sync.setAnnouncementPartsHandler { recorder.record($0) }
    }

    func settle() async {
        await sync.waitUntilIdle()
    }

    func advance(_ seconds: Int) async {
        await settle()
        for _ in 0..<seconds {
            clock.advance(by: 1)
            scheduler.runDue(advancing: 1)
            await settle()
        }
    }

    /// Moves clock and scheduler without waiting for service calls (they may be parked).
    func step(_ seconds: Int) {
        for _ in 0..<seconds {
            clock.advance(by: 1)
            scheduler.runDue(advancing: 1)
            _ = sync.counters()
        }
    }

    func times(_ kind: InMemoryVenueService.Kind) -> [TimeInterval] {
        service.calls(kind).map { $0.at.timeIntervalSince(start) }
    }

    static func raw(
        _ id: String,
        _ name: String,
        category: String = "bar",
        count: Int = 1,
        coordinate: Coordinate = here
    ) -> RawPlace {
        RawPlace(id: id, name: name, category: category, coordinate: coordinate, radiusMeters: 30,
                 cells: [CrowdCell.containing(coordinate)], count: count)
    }

    /// A fake signed part carrying `id` at offset 1.
    static func part(id: UInt64, index: Int = 0, count: Int = 1) -> Data {
        var bytes: [UInt8] = [1]
        bytes += (0..<8).map { UInt8(truncatingIfNeeded: id >> (56 - 8 * $0)) }
        bytes += [0, 0, 0, 1, 0, 60, 0, UInt8(index << 4 | count), 0]
        bytes += [UInt8](repeating: 0xEE, count: 64)
        return Data(bytes)
    }
}

/// Maps to a chosen `VenueError`, as `BackendError` does.
private struct MappedError: VenueErrorConvertible {
    let venueError: VenueError
}

@Suite struct VenueSyncTests {
    private typealias World = VenueWorld

    // MARK: Polling

    @Test func pollsPlacesEveryMinuteAndAnnouncementsEveryHalfMinuteFirstAtOnce() async {
        let world = World()
        world.sync.start()
        await world.advance(150)
        #expect(world.times(.places) == [0, 60, 120])
        #expect(world.times(.announcements) == [0, 30, 60, 90, 120, 150])
    }

    @Test func callsOfOneKindNeverOverlap() async {
        var config = VenueSyncConfig.standard
        config.requestTimeout = 10_000
        let world = World(config: config)
        world.service.holdsCalls = true
        world.sync.start()
        await world.service.waitUntilParked(count: 2)
        world.step(200)
        #expect(world.service.calls(.places).count == 1)
        #expect(world.service.calls(.announcements).count == 1)
        world.service.holdsCalls = false
        world.service.releaseAll()
        await world.settle()
        await world.advance(60)
        #expect(world.service.calls(.places).count == 2)
        #expect(world.service.maxConcurrent(.places) == 1)
        #expect(world.service.maxConcurrent(.announcements) == 1)
    }

    @Test func aTimedOutCallKeepsItsSlotUntilItReturns() async {
        // The fake honours cancellation, so the timed-out call returns at once and the next
        // tick may fetch again; the failure is counted and nothing overlaps.
        let world = World()
        world.service.holdsCalls = true
        world.sync.start()
        await world.service.waitUntilParked(count: 2)
        world.step(20)
        await world.settle()
        let counters = world.sync.counters()
        #expect(counters.placesFailures == 1)
        #expect(counters.announcementFailures == 1)
        #expect(world.sync.recentLog().contains("places fetch timed out"))
        #expect(world.service.maxConcurrent(.places) == 1)
    }

    @Test func failuresAreCountedWithoutContentAndRecover() async {
        let world = World()
        world.service.setError(InMemoryVenueService.LeakyError(detail: "SECRET-detail"), for: .places)
        world.service.setError(InMemoryVenueService.LeakyError(detail: "SECRET-detail"), for: .announcements)
        world.service.placesAnswer = (10, [World.raw("00000000000000aa", "Food court", count: 4)])
        world.sync.start()
        await world.advance(60)
        #expect(world.sync.counters().placesFailures == 2)
        #expect(world.sync.counters().announcementFailures == 3)
        #expect(world.sync.placesSnapshot() == .empty)
        #expect(!world.sync.recentLog().contains { $0.contains("SECRET") })
        #expect(world.sync.recentLog().contains("places fetch failed (LeakyError)"))

        world.service.setError(nil, for: .places)
        await world.advance(60)
        let snapshot = world.sync.placesSnapshot()
        #expect(snapshot.places.map(\.name) == ["Food court"])
        #expect(snapshot.total == 10)
        #expect(snapshot.updatedAt == world.clock.now())
        #expect(world.recorder.snapshots.last == snapshot)
        #expect(world.times(.places) == [0, 60, 120])
    }

    @Test func rawPlacesAreCheckedAndConverted() async throws {
        let world = World()
        world.service.placesAnswer = (20, [
            World.raw("00000000000000a1", "Mystery", category: "spaceport", count: 6),
            World.raw("00000000000000a2", "Bar", count: 2),
            World.raw("00000000000000A3", "Upper id"),
            World.raw("a4", "Short id"),
            World.raw("00000000000000a5", "No place", coordinate: Coordinate(latitude: 95, longitude: 0)),
            World.raw("00000000000000a6", "Nan", coordinate: Coordinate(latitude: .nan, longitude: 0)),
            World.raw("00000000000000a2", "Duplicate")
        ])
        world.sync.start()
        await world.settle()
        let snapshot = world.sync.placesSnapshot()
        #expect(snapshot.places.map(\.id) == ["00000000000000a1", "00000000000000a2"])
        let mystery = try #require(snapshot.places.first)
        #expect(mystery.category == .other)
        #expect(mystery.share == 0.3)
        #expect(mystery.level == CrowdLevel.level(count: 6, share: 0.3))
        #expect(world.sync.counters().placesSkipped == 5)
    }

    @Test func announcementPartsAreHandedUpUntouched() async {
        let world = World()
        let announcements = [[World.part(id: 7, index: 0, count: 2), World.part(id: 7, index: 1, count: 2)], [Data([9, 9])]]
        world.sync.start()
        await world.settle()
        #expect(world.recorder.parts.isEmpty)
        world.service.announcementsAnswer = announcements
        await world.advance(30)
        #expect(world.recorder.parts == [announcements])
    }

    // MARK: Uploads

    @Test func uploadGoesAtOnceWhileStarted() async {
        let world = World()
        world.sync.start()
        world.sync.uploadAnnouncement(parts: [World.part(id: 1)])
        await world.settle()
        #expect(world.service.calls(.publish).map(\.parts) == [[World.part(id: 1)]])
        #expect(world.sync.counters().uploadsDone == 1)
        await world.advance(400)
        #expect(world.service.calls(.publish).count == 1)
    }

    @Test func failingUploadIsRetriedEveryTwentySecondsForFiveMinutesThenDropped() async {
        let world = World()
        world.service.setError(InMemoryVenueService.LeakyError(detail: "SECRET text"), for: .publish)
        world.sync.start()
        world.sync.uploadAnnouncement(parts: [World.part(id: 2)])
        await world.advance(600)
        #expect(world.times(.publish) == stride(from: 0.0, through: 300, by: 20).map { $0 })
        #expect(world.sync.counters().uploadFailures == 16)
        #expect(world.sync.counters().uploadsDropped == 1)
        #expect(world.sync.recentLog().contains("announcement upload given up"))
        #expect(!world.sync.recentLog().contains { $0.contains("SECRET") })
    }

    @Test func uploadRecoversAfterAFailure() async {
        let world = World()
        world.service.setError(InMemoryVenueService.LeakyError(detail: "x"), for: .publish)
        world.sync.start()
        world.sync.uploadAnnouncement(parts: [World.part(id: 3)])
        await world.advance(25)
        world.service.setError(nil, for: .publish)
        await world.advance(100)
        #expect(world.times(.publish) == [0, 20, 40])
        #expect(world.sync.counters().uploadsDone == 1)
    }

    @Test func sameIDTwiceIsOneUploadAndMalformedPartsAreDropped() async {
        let world = World()
        world.service.holdsCalls = true
        world.sync.start()
        world.sync.uploadAnnouncement(parts: [World.part(id: 4)])
        world.sync.uploadAnnouncement(parts: [World.part(id: 4)])
        world.sync.uploadAnnouncement(parts: [])
        world.sync.uploadAnnouncement(parts: [Data([1, 2, 3])])
        await world.service.waitUntilParked(count: 3)
        world.service.holdsCalls = false
        world.service.releaseAll()
        await world.settle()
        #expect(world.service.calls(.publish).count == 1)
        #expect(world.sync.counters().uploadsDropped == 2)
    }

    @Test func uploadWaitsWhileStoppedAndGoesAtStart() async {
        let world = World()
        world.sync.uploadAnnouncement(parts: [World.part(id: 5)])
        await world.advance(30)
        #expect(world.service.calls(.publish).isEmpty)
        world.sync.start()
        await world.settle()
        #expect(world.times(.publish) == [30])
    }

    // MARK: Organizer

    @Test func saveComputesCellsAndRefreshesAtOnce() async throws {
        let world = World()
        world.sync.start()
        await world.advance(10)
        #expect(world.service.calls(.places).count == 1)
        let draft = PlaceDraft(name: "  Main stage ", category: .stage, coordinate: World.here, radiusMeters: 80)
        let id = try await world.sync.savePlace(draft, id: nil, organizerToken: World.token)
        #expect(VenueIdentifier.isValid(id))
        let call = try #require(world.service.calls(.save).first)
        #expect(call.id == id)
        #expect(call.token == World.token)
        #expect(call.draft?.name == "Main stage")
        #expect(call.cells == CrowdCell.cells(covering: World.here, radiusMeters: 80))
        await world.settle()
        #expect(world.times(.places) == [0, 10])

        let second = try await world.sync.savePlace(draft, id: "0123456789abcdef", organizerToken: World.token)
        #expect(second == "0123456789abcdef")
        let other = try await world.sync.savePlace(draft, id: nil, organizerToken: World.token)
        #expect(other != id)
    }

    @Test func refreshDuringAFetchFetchesAgainAfterIt() async throws {
        let world = World()
        world.service.holdsCalls = true
        world.sync.start()
        await world.service.waitUntilParked(count: 2)
        world.service.holdsCalls = false
        let draft = PlaceDraft(name: "Bar", category: .bar, coordinate: World.here, radiusMeters: 20)
        _ = try await world.sync.savePlace(draft, id: nil, organizerToken: World.token)
        #expect(world.service.calls(.places).count == 1)
        world.service.releaseAll()
        await world.settle()
        #expect(world.service.calls(.places).count == 2)
        #expect(world.service.maxConcurrent(.places) == 1)
    }

    @Test func invalidDraftsAndIDsNeverReachTheService() async {
        let world = World()
        let bad = PlaceDraft(name: " ", category: .bar, coordinate: World.here, radiusMeters: 20)
        let good = PlaceDraft(name: "Bar", category: .bar, coordinate: World.here, radiusMeters: 20)
        await #expect(throws: VenueError.invalidPlace) { _ = try await world.sync.savePlace(bad, id: nil, organizerToken: World.token) }
        await #expect(throws: VenueError.invalidPlace) { _ = try await world.sync.savePlace(good, id: "ABC", organizerToken: World.token) }
        await #expect(throws: VenueError.invalidPlace) { try await world.sync.deletePlace(id: "nope", organizerToken: World.token) }
        #expect(world.service.calls.isEmpty)
    }

    @Test func organizerErrorsAreMapped() async {
        let world = World()
        let draft = PlaceDraft(name: "Bar", category: .bar, coordinate: World.here, radiusMeters: 20)
        world.service.setError(MappedError(venueError: .notOrganizer), for: .save)
        await #expect(throws: VenueError.notOrganizer) { _ = try await world.sync.savePlace(draft, id: nil, organizerToken: World.token) }
        world.service.setError(VenueError.invalidPlace, for: .delete)
        await #expect(throws: VenueError.invalidPlace) { try await world.sync.deletePlace(id: "0123456789abcdef", organizerToken: World.token) }
        world.service.setError(InMemoryVenueService.LeakyError(detail: "SECRET"), for: .stats)
        await #expect(throws: VenueError.unavailable) { _ = try await world.sync.stats(organizerToken: World.token) }
        #expect(world.sync.counters().organizerFailures == 3)
        #expect(!world.sync.recentLog().contains { $0.contains("SECRET") || $0.contains(World.token) })
    }

    @Test func deleteRefreshesAndStatsPassThrough() async throws {
        let world = World()
        let stats = VenueStats(
            activeTokens: 120, occupiedCells: 14, activeGroups: 9, storedPackets: 300, places: 4, announcements: 1,
            history: [VenueStats.Sample(time: Date(timeIntervalSince1970: 100), activeTokens: 110)],
            fetchedAt: Date(timeIntervalSince1970: 160)
        )
        world.service.statsAnswer = stats
        world.sync.start()
        await world.settle()
        try await world.sync.deletePlace(id: "0123456789abcdef", organizerToken: World.token)
        await world.settle()
        #expect(world.service.calls(.delete).map(\.id) == ["0123456789abcdef"])
        #expect(world.service.calls(.places).count == 2)
        #expect(try await world.sync.stats(organizerToken: World.token) == stats)
        #expect(world.service.calls(.stats).map(\.token) == [World.token])
    }

    // MARK: Stop

    @Test func stopStopsEverything() async {
        let world = World()
        world.service.setError(InMemoryVenueService.LeakyError(detail: "x"), for: .publish)
        world.sync.start()
        world.sync.uploadAnnouncement(parts: [World.part(id: 6)])
        await world.advance(5)
        world.sync.stop()
        #expect(world.scheduler.pendingCount == 0)
        let before = world.service.calls.count
        await world.advance(600)
        #expect(world.service.calls.count == before)
        let draft = PlaceDraft(name: "Bar", category: .bar, coordinate: World.here, radiusMeters: 20)
        _ = try? await world.sync.savePlace(draft, id: nil, organizerToken: World.token)
        await world.settle()
        #expect(world.service.calls(.places).count == 1)
    }

    @Test func stopCancelsCallsInFlightAndIgnoresTheirResults() async {
        let world = World()
        world.service.placesAnswer = (3, [World.raw("00000000000000b1", "Gate")])
        world.service.holdsCalls = true
        world.sync.start()
        await world.service.waitUntilParked(count: 2)
        world.sync.stop()
        await world.settle()
        #expect(world.service.parkedCount == 0)
        #expect(world.sync.placesSnapshot() == .empty)
        #expect(world.sync.counters().placesFetches == 0)
        #expect(world.sync.counters().placesFailures == 0)

        world.service.holdsCalls = false
        world.sync.start()
        await world.settle()
        #expect(world.sync.placesSnapshot().places.map(\.name) == ["Gate"])
        #expect(world.service.calls(.places).count == 2)
    }

    @Test func keepsTheLastSnapshotAcrossStop() async {
        let world = World()
        world.service.placesAnswer = (3, [World.raw("00000000000000b1", "Gate")])
        world.sync.start()
        await world.settle()
        world.sync.stop()
        #expect(world.sync.placesSnapshot().places.count == 1)
    }
}
