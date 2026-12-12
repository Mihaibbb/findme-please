import Foundation
import Testing
@testable import FriendFinderKit

/// The announcement, place and organizer API answers as specified before the engine wiring:
/// empty streams, status from the dependencies, and refusals.
@Suite(.timeLimit(.minutes(1))) struct EngineVenueStubTests {
    private static let publicKeyHex = String(repeating: "ab", count: 32)

    private func makeEngine(organizerKey: String?, venue: Bool) -> FriendFinderEngine {
        var configuration = FriendFinderConfiguration()
        configuration.organizerPublicKeyHex = organizerKey
        let clock = ManualWallClock()
        return FriendFinderEngine(
            configuration: configuration,
            dependencies: FriendFinderEngine.Dependencies(
                link: InMemoryLinkNetwork().makeNode(name: "n"),
                location: FakeLocationSource(authorization: .whenInUse),
                store: InMemoryGroupStore(),
                environment: FakeAppEnvironment(battery: 80),
                clock: clock,
                scheduler: ManualMeshScheduler(),
                internet: nil,
                venue: venue ? InMemoryVenueService(clock: clock) : nil
            )
        )
    }

    private func first<Value>(_ stream: AsyncStream<Value>) async -> Value? {
        for await value in stream { return value }
        return nil
    }

    @Test func statusReflectsTheDependencies() {
        let bare = makeEngine(organizerKey: nil, venue: false).currentStatus()
        #expect(!bare.isOrganizer && !bare.venueAvailable && !bare.announcementsAvailable)
        let full = makeEngine(organizerKey: Self.publicKeyHex, venue: true).currentStatus()
        #expect(!full.isOrganizer && full.venueAvailable && full.announcementsAvailable)
    }

    @Test func streamsStartEmpty() async {
        let engine = makeEngine(organizerKey: Self.publicKeyHex, venue: true)
        #expect(await first(engine.announcements) == [])
        #expect(await first(engine.places) == .empty)
    }

    @Test func organizerCallsAreRefused() async {
        let engine = makeEngine(organizerKey: Self.publicKeyHex, venue: true)
        #expect(engine.unlockOrganizer(code: "anything") == false)
        engine.lockOrganizer()
        await #expect(throws: AnnouncementError.notOrganizer) {
            try await engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 10)
        }
        let draft = PlaceDraft(
            name: "Scena", category: .stage,
            coordinate: Coordinate(latitude: 44.4355, longitude: 26.1025), radiusMeters: 50
        )
        await #expect(throws: VenueError.unavailable) { try await engine.savePlace(draft, id: nil) }
        await #expect(throws: VenueError.unavailable) { try await engine.deletePlace(id: "a000000000000001") }
        await #expect(throws: VenueError.unavailable) { try await engine.venueStats() }
    }
}
