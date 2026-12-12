import Foundation
import Testing
@testable import FriendFinderKit

/// Organizer mode and places wired into the engine.
@Suite(.timeLimit(.minutes(1))) struct EngineOrganizerTests {
    typealias Support = AnnouncementTestSupport

    private static let draft = PlaceDraft(
        name: "  Scena mare  ", category: .stage,
        coordinate: Coordinate(latitude: 44.4355, longitude: 26.1025), radiusMeters: 50
    )

    private static func rawPlace(_ id: String, name: String, count: Int) -> RawPlace {
        RawPlace(
            id: id, name: name, category: "bar",
            coordinate: Coordinate(latitude: 44.43, longitude: 26.10), radiusMeters: 30,
            cells: [], count: count
        )
    }

    // MARK: Status

    @Test func statusReflectsTheDependencies() {
        let h = EngineHarness()
        let bare = h.makeNode("bare").engine.currentStatus()
        #expect(!bare.isOrganizer && !bare.venueAvailable && !bare.announcementsAvailable)
        let full = h.makeNode("full", venue: true, configuration: Support.configuration).engine.currentStatus()
        #expect(!full.isOrganizer && full.venueAvailable && full.announcementsAvailable)
        let malformed: FriendFinderEngine = h.makeNode("bad", configuration: Support.configuration(key: "not hex")).engine
        #expect(malformed.currentStatus().announcementsAvailable == false)
        #expect(malformed.currentDiagnostics().recentLog.contains { $0.hasSuffix(" organizer public key is not a valid key: announcements off") })
    }

    @Test func streamsStartEmpty() async {
        let h = EngineHarness(configuration: Support.configuration)
        let engine = h.makeNode("n", venue: true).engine!
        var announcements = engine.announcements.makeAsyncIterator()
        var places = engine.places.makeAsyncIterator()
        #expect(await announcements.next() == [])
        #expect(await places.next() == .empty)
    }

    // MARK: Unlocking

    @Test func unlockingNeedsTheRightCodeAndSurvivesARestart() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let node = h.makeNode("o", store: store)
        #expect(node.engine.unlockOrganizer(code: "wrong code") == false)
        #expect(node.engine.unlockOrganizer(code: "") == false)
        #expect(node.engine.currentStatus().isOrganizer == false)
        #expect(store.stored?.organizerCode == nil)

        // Surrounding whitespace is ignored, as by the credentials.
        #expect(node.engine.unlockOrganizer(code: " \(AnnouncementFixtures.code)\n"))
        #expect(node.engine.currentStatus().isOrganizer)
        #expect(store.stored?.organizerCode != nil)

        node.engine = nil
        h.rebuildEngine(node)
        #expect(node.engine.currentStatus().isOrganizer)
        _ = try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 5)

        node.engine.lockOrganizer()
        #expect(node.engine.currentStatus().isOrganizer == false)
        #expect(store.stored?.organizerCode == nil)
        node.engine = nil
        h.rebuildEngine(node)
        #expect(node.engine.currentStatus().isOrganizer == false)
        await #expect(throws: AnnouncementError.notOrganizer) {
            try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 5)
        }
    }

    @Test func withoutAConfiguredKeyNothingUnlocks() {
        let h = EngineHarness()
        let node = h.makeNode("o")
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code) == false)
        #expect(node.engine.currentStatus().isOrganizer == false)
    }

    /// Organizer mode stays off, but the code is kept: only `lockOrganizer()` erases it.
    @Test func aStoredCodeForAnotherKeyIsKeptButLocked() {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore(PersistedState(organizerCode: Support.otherCode))
        let node = h.makeNode("o", store: store)
        #expect(node.engine.currentStatus().isOrganizer == false)
        #expect(store.stored?.organizerCode == Support.otherCode)
        #expect(store.saveCount == 0)
    }

    @Test func theOrganizerCodeSurvivesTheKeychainEncoding() throws {
        let state = PersistedState(crowdSharing: true, organizerCode: AnnouncementFixtures.code)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        #expect(decoded.organizerCode == AnnouncementFixtures.code)
        #expect(decoded.crowdSharing)
        let old = Data(#"{"displayName":"Ioana","knownFriends":[],"isSharing":true,"wasRunning":false}"#.utf8)
        #expect(try JSONDecoder().decode(PersistedState.self, from: old).organizerCode == nil)
    }

    @Test func theOrganizersOwnAnnouncementStaysSilentAfterARelaunch() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let node = h.makeNode("o", store: store)
        try await node.engine.start()
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let witness = RelayOnlyPhone(h, name: "witness")
        h.network.connect(witness.link, node.link)
        h.settle()
        let sent = try await node.engine.sendAnnouncement(text: AnnouncementFixtures.fourPartText, kind: .information, validMinutes: 30)
        h.advance(1)
        let parts = Support.announcementFrames(from: node.link, to: witness.link).map(\.payload)
        #expect(parts.count == 4)
        #expect(store.stored?.notifiedAnnouncements.map(\.id) == [sent.id])
        #expect(store.stored?.notifiedAnnouncements.first?.expiresAt == sent.expiresAt)

        // Relaunched: organizer mode comes back from the store; the announcement list does not.
        node.engine = nil
        h.rebuildEngine(node)
        try await node.engine.start()
        let reader = AnnouncementEventReader(node.engine)
        #expect(node.engine.currentAnnouncements().isEmpty)
        let neighbour = RelayOnlyPhone(h, name: "neighbour")
        h.network.connect(neighbour.link, node.link)
        h.settle()
        for part in parts { neighbour.send(part: part) }
        h.settle()
        #expect(node.engine.currentAnnouncements() == [sent])
        #expect(node.engine.currentAnnouncementCounters().completed == 1)
        #expect(node.engine.currentAnnouncementCounters().events == 0)
        #expect(await reader.read().isEmpty)
    }

    // MARK: Sending

    @Test func sendingValidatesLikeTheAPISays() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let node = h.makeNode("o")
        await #expect(throws: AnnouncementError.notOrganizer) {
            try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 10)
        }
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        await #expect(throws: AnnouncementError.emptyText) {
            try await node.engine.sendAnnouncement(text: " \n ", kind: .information, validMinutes: 10)
        }
        await #expect(throws: AnnouncementError.textTooLong) {
            try await node.engine.sendAnnouncement(text: String(repeating: "a", count: 305), kind: .information, validMinutes: 10)
        }
        for minutes in [0, 1441, -5] {
            await #expect(throws: AnnouncementError.invalidDuration) {
                try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: minutes)
            }
        }
        #expect(node.engine.currentAnnouncements().isEmpty)
        let longest = try await node.engine.sendAnnouncement(text: String(repeating: "a", count: 304), kind: .urgent, validMinutes: 1440)
        #expect(longest.text.utf8.count == 304)
        #expect(node.engine.currentAnnouncements() == [longest])
    }

    // MARK: Places

    @Test func placesFlowToTheStream() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let node = h.makeNode("n", venue: true)
        let venue = try #require(node.venue)
        venue.placesAnswer = (total: 10, places: [
            Self.rawPlace("a000000000000001", name: "Bar", count: 2),
            Self.rawPlace("a000000000000002", name: "Scena", count: 6)
        ])
        try await node.engine.start()
        await h.settleAsync()
        var iterator = node.engine.places.makeAsyncIterator()
        let snapshot = try #require(await iterator.next())
        #expect(snapshot.places.map(\.name) == ["Scena", "Bar"])
        #expect(snapshot.total == 10)
        #expect(snapshot.places.first?.level == CrowdLevel.level(count: 6, share: 0.6))

        // A later fetch with a change is the next value; the snapshot stays after stop.
        venue.placesAnswer = (total: 10, places: [Self.rawPlace("a000000000000001", name: "Bar", count: 9)])
        await h.advanceAsync(61)
        let next = try #require(await iterator.next())
        #expect(next.places.map(\.count) == [9])
        node.engine.stop()
        var again = node.engine.places.makeAsyncIterator()
        #expect(await again.next() == next)
    }

    @Test func placeEditsAndStatsNeedTheOrganizerAndCarryOnlyTheToken() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let node = h.makeNode("o", venue: true)
        let venue = try #require(node.venue)
        try await node.engine.start()
        await h.settleAsync()

        await #expect(throws: VenueError.notOrganizer) { try await node.engine.savePlace(Self.draft, id: nil) }
        await #expect(throws: VenueError.notOrganizer) { try await node.engine.deletePlace(id: "a000000000000001") }
        await #expect(throws: VenueError.notOrganizer) { try await node.engine.venueStats() }
        #expect(venue.calls(.save).isEmpty && venue.calls(.delete).isEmpty && venue.calls(.stats).isEmpty)

        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let id = try await node.engine.savePlace(Self.draft, id: nil)
        #expect(VenueIdentifier.isValid(id))
        let save = try #require(venue.calls(.save).first)
        #expect(save.id == id)
        #expect(save.token == AnnouncementFixtures.backendTokenHex)
        #expect(save.draft?.name == "Scena mare")
        #expect(!save.cells.isEmpty)
        let replaced = try await node.engine.savePlace(Self.draft, id: "b000000000000002")
        #expect(replaced == "b000000000000002")

        try await node.engine.deletePlace(id: id)
        #expect(venue.calls(.delete).first?.token == AnnouncementFixtures.backendTokenHex)

        venue.statsAnswer = VenueStats(
            activeTokens: 42, occupiedCells: 7, activeGroups: 3, storedPackets: 9,
            places: 2, announcements: 1, history: [], fetchedAt: h.clock.now()
        )
        let stats = try await node.engine.venueStats()
        #expect(stats.activeTokens == 42)
        #expect(venue.calls(.stats).first?.token == AnnouncementFixtures.backendTokenHex)

        var bad = Self.draft
        bad.radiusMeters = 5
        await #expect(throws: VenueError.invalidPlace) { try await node.engine.savePlace(bad, id: nil) }
        await #expect(throws: VenueError.invalidPlace) { try await node.engine.deletePlace(id: "NOT-AN-ID") }

        // A backend failure is `.unavailable`, and its text never reaches the log.
        venue.setError(InMemoryVenueService.LeakyError(detail: "secret detail"), for: .stats)
        await #expect(throws: VenueError.unavailable) { try await node.engine.venueStats() }
        venue.setError(VenueError.notOrganizer, for: .save)
        await #expect(throws: VenueError.notOrganizer) { try await node.engine.savePlace(Self.draft, id: nil) }
        #expect(!node.engine.currentDiagnostics().recentLog.contains { $0.contains("secret detail") })
    }

    @Test func withoutAVenueServiceEditsAreUnavailable() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let node = h.makeNode("o")
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        await #expect(throws: VenueError.unavailable) { try await node.engine.savePlace(Self.draft, id: nil) }
        await #expect(throws: VenueError.unavailable) { try await node.engine.deletePlace(id: "a000000000000001") }
        await #expect(throws: VenueError.unavailable) { try await node.engine.venueStats() }
        var bad = Self.draft
        bad.name = ""
        await #expect(throws: VenueError.invalidPlace) { try await node.engine.savePlace(bad, id: nil) }
        var iterator = node.engine.places.makeAsyncIterator()
        #expect(await iterator.next() == .empty)
    }

    // MARK: The code stays on the phone

    @Test func theCodeNeverLeavesTheEngine() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let o = h.makeNode("o", displayName: "Org", internet: true, venue: true)
        let peer = h.makeNode("p", internet: true)
        let invite = o.engine.createGroup()
        try peer.engine.join(invite)
        for node in [o, peer] { try await node.engine.start() }
        h.network.connect(o.link, peer.link)
        await h.settleAsync()

        let code = AnnouncementFixtures.code
        #expect(o.engine.unlockOrganizer(code: "\(code) typo") == false)
        #expect(o.engine.unlockOrganizer(code: code))
        _ = try await o.engine.sendAnnouncement(text: AnnouncementFixtures.fourPartText, kind: .urgent, validMinutes: 30)
        _ = try await o.engine.savePlace(Self.draft, id: nil)
        _ = try await o.engine.venueStats()
        await h.advanceAsync(130)

        let needles = [Data(code.utf8), Data("typo".utf8)]
        func leaks(_ data: Data) -> Bool { needles.contains { data.range(of: $0) != nil } }
        let frames = o.link.linkIDs(to: peer.link).flatMap { o.link.sentFrames(on: $0) }
            + peer.link.linkIDs(to: o.link).flatMap { peer.link.sentFrames(on: $0) }
        #expect(!frames.isEmpty)
        #expect(!frames.contains(where: leaks))
        #expect(!h.internet.allPackets.contains { leaks($0.packet) })
        let venue = try #require(o.venue)
        for call in venue.calls {
            #expect(call.token == nil || call.token == AnnouncementFixtures.backendTokenHex)
            #expect(!call.parts.contains(where: leaks))
            #expect(!(call.draft?.name.contains(code) ?? false))
        }
        let logs = [o, peer].flatMap { $0.engine.currentDiagnostics().recentLog }
        #expect(!logs.contains { $0.contains(code) || $0.contains("typo") || $0.contains(AnnouncementFixtures.backendTokenHex) })
        #expect(!logs.contains { $0.contains("Concertul") })
    }
}
