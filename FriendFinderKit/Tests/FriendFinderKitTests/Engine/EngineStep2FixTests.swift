import Foundation
import Testing
@testable import FriendFinderKit

/// Findings of the review of the merged announcements and organizer mode (step 2 fixes).
@Suite(.timeLimit(.minutes(1))) struct EngineStep2FixTests {
    typealias Support = AnnouncementTestSupport

    private static let storedGroup = PersistedState.Group(
        key: Data(repeating: 7, count: 32), memberID: 0x0123, inviterName: "Ana"
    )

    /// A phone with a venue service whose backend answers `announcements`.
    private func venuePhone(
        _ h: EngineHarness,
        store: InMemoryGroupStore,
        announcements: [[Data]]
    ) throws -> EngineNode {
        let node = h.makeNode("p", store: store, venue: true)
        try #require(node.venue).announcementsAnswer = announcements
        return node
    }

    private func relaunch(_ h: EngineHarness, _ node: EngineNode) {
        node.engine = nil
        h.rebuildEngine(node)
    }

    // MARK: 1. One event per announcement per install, across relaunches

    @Test func anAnnouncementIsNotifiedOnlyOnceAcrossRelaunches() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let parts = try Support.parts(id: 0x1111, text: AnnouncementFixtures.fourPartText, issuedAt: h.clock.now())
        let node = try venuePhone(h, store: store, announcements: [parts])
        let reader = AnnouncementEventReader(node.engine)
        try await node.engine.start()
        let savesBeforeFetch = store.saveCount
        await h.settleAsync()
        let shown = try #require(node.engine.currentAnnouncements().first)
        #expect(await reader.read() == [shown])
        // Four parts, one new ID: one write.
        #expect(store.saveCount == savesBeforeFetch + 1)

        // The next fetch brings the same parts: no event, no write.
        await h.advanceAsync(31)
        #expect(node.engine.currentAnnouncementCounters().duplicates >= parts.count)
        #expect(store.saveCount == savesBeforeFetch + 1)

        for _ in 0..<2 {
            relaunch(h, node)
            try await node.engine.start()
            await h.settleAsync()
            #expect(node.engine.currentAnnouncements() == [shown])
            #expect(node.engine.currentAnnouncementCounters().completed == 1)
            #expect(node.engine.currentAnnouncementCounters().events == 0)
        }
    }

    @Test func whileTheStoreIsUnreadableEventsWaitAndOnlyNewOnesAreEmitted() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let now = h.clock.now()
        let old = try Support.parts(id: 0x0001, text: "Vechi", issuedAt: now)
        let new = try Support.parts(id: 0x0002, text: "Nou", issuedAt: now.addingTimeInterval(1))
        let node = try venuePhone(h, store: store, announcements: [old])
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().events == 1)

        // A relaunch before the first unlock: the store cannot be read.
        store.setAvailable(false)
        try #require(node.venue).announcementsAnswer = [new, old]
        relaunch(h, node)
        let reader = AnnouncementEventReader(node.engine)
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncements().map(\.id) == [0x0002, 0x0001])
        #expect(node.engine.currentAnnouncementCounters().events == 0)

        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        let events = await reader.read()
        #expect(events.map(\.id) == [0x0002])
        #expect(node.engine.currentAnnouncementCounters().events == 1)

        // Both are remembered now: a later relaunch notifies neither.
        relaunch(h, node)
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().completed == 2)
        #expect(node.engine.currentAnnouncementCounters().events == 0)
    }

    @Test func theNotifiedListIsBoundedAndNeverDropsTheNewEntry() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let now = h.clock.now()
        // Full of entries that all expire after the new announcement does.
        let full = (0..<FriendFinderEngine.maxNotifiedAnnouncements).map {
            PersistedState.NotifiedAnnouncement(id: UInt64(0x9000 + $0), expiresAt: now.addingTimeInterval(86_400 + Double($0)))
        }
        let store = InMemoryGroupStore(PersistedState(notifiedAnnouncements: full))
        let parts = try Support.parts(id: 0x0042, issuedAt: now, validMinutes: 10)
        let node = try venuePhone(h, store: store, announcements: [parts])
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().events == 1)
        let stored = try #require(store.stored?.notifiedAnnouncements)
        #expect(stored.count == FriendFinderEngine.maxNotifiedAnnouncements)
        #expect(stored.contains { $0.id == 0x0042 })
        #expect(!stored.contains { $0.id == 0x9000 }) // the one expiring first went

        relaunch(h, node)
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().events == 0)
    }

    @Test func expiredEntriesAreDroppedWhenANewOneIsAdded() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        typealias Entry = PersistedState.NotifiedAnnouncement
        let base = [Entry(id: 1, expiresAt: now.addingTimeInterval(-1)), Entry(id: 2, expiresAt: now.addingTimeInterval(60))]
        // Nothing new: the list is returned as is, expired entry included (no write).
        #expect(FriendFinderEngine.addingNotified([Entry(id: 2, expiresAt: now)], to: base, now: now) == base)
        let added = FriendFinderEngine.addingNotified([Entry(id: 3, expiresAt: now.addingTimeInterval(30))], to: base, now: now)
        #expect(added.map(\.id) == [2, 3])
    }

    @Test func aBlobWithoutTheNotifiedListStillDecodes() throws {
        let old = Data(#"{"displayName":"Ioana","knownFriends":[],"isSharing":true,"wasRunning":true,"organizerCode":"x"}"#.utf8)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: old)
        #expect(decoded.notifiedAnnouncements.isEmpty)
        #expect(decoded.organizerCode == "x" && decoded.wasRunning)
        let entry = PersistedState.NotifiedAnnouncement(id: .max, expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
        let state = PersistedState(notifiedAnnouncements: [entry])
        #expect(try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state)) == state)
    }

    // MARK: 2. The organizer's own announcement after a relaunch

    @Test func theOrganizerIsNotNotifiedOfItsOwnAnnouncementAfterARelaunch() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let node = h.makeNode("o", store: store, venue: true)
        let venue = try #require(node.venue)
        try await node.engine.start()
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let sent = try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 30)
        await h.settleAsync()
        let uploaded = try #require(venue.calls(.publish).first).parts
        venue.announcementsAnswer = [uploaded]

        relaunch(h, node)
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncements() == [sent])
        #expect(node.engine.currentAnnouncementCounters().completed == 1)
        #expect(node.engine.currentAnnouncementCounters().events == 0)
    }

    @Test func anAnnouncementSentWhileTheStoreIsUnreadableIsRememberedOnceItIsRead() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let earlier = PersistedState.NotifiedAnnouncement(id: 0x0e, expiresAt: h.clock.now().addingTimeInterval(3600))
        let store = InMemoryGroupStore(
            PersistedState(group: Self.storedGroup, notifiedAnnouncements: [earlier]), available: false
        )
        let node = h.makeNode("o", store: store, venue: true)
        let venue = try #require(node.venue)
        try await node.engine.start()
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let sent = try await node.engine.sendAnnouncement(text: "Salut", kind: .information, validMinutes: 30)
        await h.settleAsync()

        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        let stored = try #require(store.stored)
        #expect(Set(stored.notifiedAnnouncements.map(\.id)) == [0x0e, sent.id])
        #expect(stored.group == Self.storedGroup)
        #expect(stored.organizerCode == AnnouncementFixtures.code)

        venue.announcementsAnswer = [try #require(venue.calls(.publish).first).parts]
        relaunch(h, node)
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().completed == 1)
        #expect(node.engine.currentAnnouncementCounters().events == 0)
    }

    // MARK: 3. Expiry while stopped

    @Test func anAnnouncementLeavesTheStreamAtItsExpiryWhileStopped() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        try await phone.engine.start()
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.settle()
        let issued = h.clock.now()
        raw.send(part: try #require(try Support.parts(id: 0x3333, issuedAt: issued, validMinutes: 1).first))
        h.settle()
        let shown = try #require(phone.engine.currentAnnouncements().first)
        phone.engine.stop()

        var iterator = phone.engine.announcements.makeAsyncIterator()
        #expect(await iterator.next() == [shown])
        h.advance(58)
        #expect(phone.engine.currentAnnouncements() == [shown])
        h.advance(2.5)
        // `require`: with the defect the next value never comes.
        try #require(phone.engine.currentAnnouncements().isEmpty)
        #expect(await iterator.next() == [])
    }

    // MARK: 4. A choice made while the store is unreadable wins at the merge

    @Test func anUnlockWhileTheStoreIsUnreadableSurvivesTheLoad() throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore(
            PersistedState(displayName: "Ana", group: Self.storedGroup, crowdSharing: true),
            available: false
        )
        let node = h.makeNode("o", store: store)
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        #expect(store.stored?.organizerCode == nil) // nothing saved over the unreadable state

        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        let status = node.engine.currentStatus()
        #expect(status.isOrganizer)
        #expect(status.group?.myID == FriendID(rawValue: 0x0123))
        #expect(status.isCrowdSharing)
        #expect(status.displayName == "Ana")
        let stored = try #require(store.stored)
        #expect(stored.organizerCode == AnnouncementFixtures.code)
        #expect(stored.group == Self.storedGroup)
        #expect(stored.crowdSharing)

        relaunch(h, node)
        #expect(node.engine.currentStatus().isOrganizer)
    }

    @Test func aLockWhileTheStoreIsUnreadableIsNotUndoneByTheStoredCode() throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore(
            PersistedState(group: Self.storedGroup, crowdSharing: true, organizerCode: AnnouncementFixtures.code),
            available: false
        )
        let node = h.makeNode("o", store: store)
        #expect(node.engine.currentStatus().isOrganizer == false)
        node.engine.lockOrganizer()

        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        #expect(node.engine.currentStatus().isOrganizer == false)
        let stored = try #require(store.stored)
        #expect(stored.organizerCode == nil)
        #expect(stored.group == Self.storedGroup)
        #expect(stored.crowdSharing)

        relaunch(h, node)
        #expect(node.engine.currentStatus().isOrganizer == false)
    }

    @Test func anUnlockThenALockWhileUnreadableEndsLocked() throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore(PersistedState(organizerCode: AnnouncementFixtures.code), available: false)
        let node = h.makeNode("o", store: store)
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        node.engine.lockOrganizer()
        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        #expect(node.engine.currentStatus().isOrganizer == false)
        #expect(store.stored?.organizerCode == nil)
    }

    @Test func withoutAChoiceTheStoredCodeIsLoaded() throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore(PersistedState(organizerCode: AnnouncementFixtures.code), available: false)
        let node = h.makeNode("o", store: store)
        #expect(node.engine.currentStatus().isOrganizer == false)
        let saves = store.saveCount
        store.setAvailable(true)
        node.environment.makeProtectedDataAvailable()
        h.fence()
        #expect(node.engine.currentStatus().isOrganizer)
        #expect(store.stored?.organizerCode == AnnouncementFixtures.code)
        #expect(store.saveCount == saves) // nothing changed: nothing written
    }

    // MARK: 5. A stored code that does not match the configured key is kept

    @Test func aStoredCodeSurvivesABuildWithoutTheKey() throws {
        let h = EngineHarness(configuration: Support.configuration)
        let store = InMemoryGroupStore()
        let node = h.makeNode("o", store: store)
        #expect(node.engine.unlockOrganizer(code: AnnouncementFixtures.code))

        // A build with no key, then one with another key: organizer mode off, code kept.
        for key in [nil, OrganizerCredentials(code: Support.otherCode).publicKeyHex] {
            node.configuration = Support.configuration(key: key)
            relaunch(h, node)
            #expect(node.engine.currentStatus().isOrganizer == false)
            #expect(store.stored?.organizerCode == AnnouncementFixtures.code)
            let log = node.engine.currentDiagnostics().recentLog
            #expect(log.contains { $0.hasSuffix(" stored organizer code does not match the configured key: organizer mode off") })
            #expect(!log.contains { $0.contains(AnnouncementFixtures.code) })
        }

        // Back on the right key: unlocked again, without asking for the code.
        node.configuration = nil
        relaunch(h, node)
        #expect(node.engine.currentStatus().isOrganizer)

        // Only a lock erases it, even when the code does not match the key.
        node.configuration = Support.configuration(key: nil)
        relaunch(h, node)
        node.engine.lockOrganizer()
        #expect(store.stored?.organizerCode == nil)
    }

    // MARK: 5b. One fetch, one write

    @Test func aFetchThatCompletesSeveralAnnouncementsWritesTheStoreOnce() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let start = h.clock.now()
        let fetched = try (0..<5).map { index in
            try Support.parts(id: UInt64(0x700 + index), text: "Anunț \(index)", issuedAt: start.addingTimeInterval(Double(index)))
        }
        h.advance(5)
        let store = InMemoryGroupStore()
        let node = try venuePhone(h, store: store, announcements: fetched.reversed())
        try await node.engine.start()
        let savesBeforeFetch = store.saveCount
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().events == fetched.count)
        #expect(Set(try #require(store.stored).notifiedAnnouncements.map(\.id)) == Set((0..<5).map { UInt64(0x700 + $0) }))
        // Five new IDs, one write.
        #expect(store.saveCount == savesBeforeFetch + 1)
    }

    // MARK: 6. A burst of announcement events is not dropped

    @Test func aFullStoreOfAnnouncementsInOneFetchReachesASlowReader() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let start = h.clock.now()
        let burst = try (0..<AnnouncementStore.defaultCapacity).map { index in
            try Support.parts(id: UInt64(0x600 + index), text: "Anunț \(index)", issuedAt: start.addingTimeInterval(Double(index)))
        }
        h.advance(Double(burst.count))
        let node = try venuePhone(h, store: InMemoryGroupStore(), announcements: burst.reversed())
        let key = try #require(node.engine.createGroup().key)
        var iterator = node.engine.events.makeAsyncIterator()
        try await node.engine.start()
        await h.settleAsync()
        #expect(node.engine.currentAnnouncementCounters().events == burst.count)

        // A ping after the burst marks its end; nothing has been read yet.
        let ping = try sealedFrame(
            .ping(PingPacket(from: FriendID(rawValue: 0x5717), to: node.memberID)), key: key, sentAtMillis: h.nowMillis
        )
        node.engine.ingestForTesting(ping)
        var received: [UInt64] = []
        reading: while let event = await iterator.next() {
            switch event {
            case .announcementReceived(let announcement): received.append(announcement.id)
            case .pingReceived, .seekReceived, .seekSeen: break reading
            }
        }
        #expect(Set(received) == Set((0..<burst.count).map { UInt64(0x600 + $0) }))
        #expect(received.count == burst.count)
    }

    // MARK: 8. Error precedence of the organizer calls

    @Test func withoutAVenueServiceALockedPhoneIsToldItIsNotTheOrganizer() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let node = h.makeNode("o")
        let draft = PlaceDraft(
            name: "Bar", category: .bar, coordinate: Coordinate(latitude: 44.43, longitude: 26.10), radiusMeters: 30
        )
        var invalid = draft
        invalid.name = ""
        // Locked comes first: before the missing venue service and before an invalid argument.
        for candidate in [draft, invalid] {
            await #expect(throws: VenueError.notOrganizer) { try await node.engine.savePlace(candidate, id: nil) }
        }
        for id in ["a000000000000001", "NOT-AN-ID"] {
            await #expect(throws: VenueError.notOrganizer) { try await node.engine.deletePlace(id: id) }
        }
        await #expect(throws: VenueError.notOrganizer) { try await node.engine.venueStats() }
    }
}
