import Foundation
import Testing
@testable import FriendFinderKit

/// Reads the announcement events of one engine. `AnnouncementCounters.events` says how many
/// were emitted, so reading never waits for one that will not come.
final class AnnouncementEventReader {
    private let engine: FriendFinderEngine
    private var iterator: AsyncStream<FriendFinderEvent>.AsyncIterator
    private(set) var announcements: [Announcement] = []

    init(_ engine: FriendFinderEngine) {
        self.engine = engine
        iterator = engine.events.makeAsyncIterator()
    }

    func read() async -> [Announcement] {
        let emitted = engine.currentAnnouncementCounters().events
        while announcements.count < emitted, let event = await iterator.next() {
            if case .announcementReceived(let announcement) = event {
                announcements.append(announcement)
            }
        }
        return announcements
    }
}

/// A phone that runs only the mesh relay: it says hello, relays like any phone, and lets a
/// test put any frame on its links.
final class RelayOnlyPhone {
    let link: InMemoryLinkLayer
    let mesh: MeshRelay

    init(_ h: EngineHarness, name: String) {
        link = h.network.makeNode(name: name)
        mesh = MeshRelay(link: link, clock: h.clock, scheduler: h.scheduler)
        let mesh = self.mesh
        h.network.addBarrier { mesh.waitUntilIdle() }
        mesh.start()
    }

    /// Sends `part` in a fresh announcement frame from this phone.
    func send(part: Data) {
        let header = mesh.makeHeader(type: .announcement, payloadLength: part.count)
        mesh.send(MeshFrame(header: header, payload: part))
    }
}

enum AnnouncementTestSupport {
    static var configuration: FriendFinderConfiguration {
        var configuration = FriendFinderConfiguration()
        configuration.organizerPublicKeyHex = AnnouncementFixtures.publicKeyHex
        return configuration
    }

    static let otherCode = "another-organizer-code-0002"

    static func configuration(key: String?) -> FriendFinderConfiguration {
        var configuration = FriendFinderConfiguration()
        configuration.organizerPublicKeyHex = key
        return configuration
    }

    /// The signed parts of one announcement, issued at `issuedAt`.
    static func parts(
        id: UInt64,
        text: String = "Concertul începe la 22:00",
        kind: AnnouncementKind = .information,
        issuedAt: Date,
        validMinutes: Int = 60,
        code: String = AnnouncementFixtures.code
    ) throws -> [Data] {
        try AnnouncementCodec.makeParts(
            id: id, kind: kind, text: text, issuedAt: issuedAt, validMinutes: validMinutes,
            credentials: OrganizerCredentials(code: code)
        )
    }

    /// The announcement frames `node` sent on every link it has to `other`, closed ones too
    /// are not tracked: only the open ones.
    static func announcementFrames(from node: InMemoryLinkLayer, to other: InMemoryLinkLayer) -> [MeshFrame] {
        node.linkIDs(to: other).flatMap { node.sentAnnouncementFrames(on: $0) }
    }

    /// The announcement ID carried in a part (bytes 1..<9).
    static func id(of part: Data) -> UInt64 {
        Data(part).dropFirst().prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    }
}

@Suite(.timeLimit(.minutes(1))) struct EngineAnnouncementTests {
    typealias Support = AnnouncementTestSupport

    /// O - P1 - P2 in a line, each in a different group (P2 in none), all configured with
    /// the organizer key; O unlocked as organizer.
    private func line(_ h: EngineHarness) async throws -> (o: EngineNode, p1: EngineNode, p2: EngineNode) {
        let o = h.makeNode("o", displayName: "Org")
        let p1 = h.makeNode("p1", displayName: "Ana")
        let p2 = h.makeNode("p2", displayName: "Bogdan")
        _ = o.engine.createGroup()
        _ = p1.engine.createGroup()
        for node in [o, p1, p2] { try await node.engine.start() }
        h.network.connect(o.link, p1.link)
        h.network.connect(p1.link, p2.link)
        h.settle()
        #expect(o.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        return (o, p1, p2)
    }

    // MARK: Spreading

    @Test func anAnnouncementCrossesTwoHopsOfStrangersAndIsShownOnceEach() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let (o, p1, p2) = try await line(h)
        let at1 = AnnouncementEventReader(p1.engine)
        let at2 = AnnouncementEventReader(p2.engine)
        let atO = AnnouncementEventReader(o.engine)

        let sent = try await o.engine.sendAnnouncement(text: "  Concertul începe la 22:00  ", kind: .scheduleChange, validMinutes: 30)
        #expect(sent.text == "Concertul începe la 22:00")
        #expect(sent.kind == .scheduleChange)
        #expect(sent.expiresAt.timeIntervalSince(sent.issuedAt) == 30 * 60)
        h.advance(1)
        #expect(p2.engine.currentAnnouncements() == [sent]) // before the first copy
        h.advance(9) // the copies at 2 s and 6 s

        for (node, reader) in [(p1, at1), (p2, at2)] {
            #expect(await reader.read() == [sent])
            #expect(node.engine.currentAnnouncementCounters().events == 1)
            #expect(node.engine.currentAnnouncements() == [sent])
        }
        // The sender lists it but gets no event.
        #expect(o.engine.currentAnnouncements() == [sent])
        #expect(await atO.read().isEmpty)
        #expect(o.engine.currentAnnouncementCounters().events == 0)

        // P2 has no link to O: it got the frames P1 relayed, sent by O's session.
        #expect(o.link.linkIDs(to: p2.link).isEmpty)
        let relayed = Support.announcementFrames(from: p1.link, to: p2.link)
        #expect(!relayed.isEmpty)
        #expect(relayed.allSatisfy { $0.header.senderID == o.engine.sessionID })
        // Three sends of one part; the two copies were dropped by P1 as already seen.
        #expect(Support.announcementFrames(from: o.link, to: p1.link).count == 3)
        #expect(relayed.count == 1)
        #expect(o.engine.currentAnnouncementCounters().framesSent == 3)

        // A stream opened now starts with the list.
        var iterator = p2.engine.announcements.makeAsyncIterator()
        #expect(await iterator.next() == [sent])
    }

    @Test func aPhoneThatLinksLaterGetsItOnLinkUp() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let (o, p1, _) = try await line(h)
        let sent = try await o.engine.sendAnnouncement(text: "Ploaie la ora 20", kind: .weather, validMinutes: 60)
        h.advance(180)

        let late = h.makeNode("late")
        try await late.engine.start()
        let reader = AnnouncementEventReader(late.engine)
        h.network.connect(p1.link, late.link)
        h.settle() // no time passes: only the link-up catch-up can carry it
        #expect(late.engine.currentAnnouncements() == [sent])
        #expect(await reader.read() == [sent])
        #expect(Support.announcementFrames(from: p1.link, to: late.link).count == 1)
    }

    @Test(arguments: [true, false])
    func aPhoneWithAnotherKeyOrNoneShowsNothingButRelays(otherKey: Bool) async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let o = h.makeNode("o")
        let stranger = h.makeNode(
            "x",
            configuration: Support.configuration(key: otherKey ? OrganizerCredentials(code: Support.otherCode).publicKeyHex : nil)
        )
        let far = h.makeNode("far")
        for node in [o, stranger, far] { try await node.engine.start() }
        h.network.connect(o.link, stranger.link)
        h.network.connect(stranger.link, far.link)
        h.settle()
        #expect(o.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        #expect(stranger.engine.unlockOrganizer(code: AnnouncementFixtures.code) == false)
        #expect(stranger.engine.currentStatus().announcementsAvailable == otherKey)

        let sent = try await o.engine.sendAnnouncement(text: "Intrarea de nord e închisă", kind: .urgent, validMinutes: 15)
        h.advance(10)

        #expect(stranger.engine.currentAnnouncements().isEmpty)
        let counters = stranger.engine.currentAnnouncementCounters()
        #expect(counters.events == 0)
        if otherKey {
            #expect(counters.invalid == 1)
        } else {
            #expect(counters.ignoredWithoutKey == 1)
        }
        #expect(far.engine.currentAnnouncements() == [sent])
        #expect(!Support.announcementFrames(from: stranger.link, to: far.link).isEmpty)
    }

    // MARK: Forgery

    @Test func anAnnouncementSignedWithAnotherCodeIsNeitherStoredNorShown() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let forgerKey = OrganizerCredentials(code: Support.otherCode).publicKeyHex
        let forger = h.makeNode("f", configuration: Support.configuration(key: forgerKey))
        let p1 = h.makeNode("p1")
        let p2 = h.makeNode("p2")
        for node in [forger, p1, p2] { try await node.engine.start() }
        h.network.connect(forger.link, p1.link)
        h.network.connect(p1.link, p2.link)
        h.settle()
        #expect(forger.engine.unlockOrganizer(code: Support.otherCode))

        _ = try await forger.engine.sendAnnouncement(text: "Evacuați incinta", kind: .urgent, validMinutes: 30)
        h.advance(10)
        for node in [p1, p2] {
            #expect(node.engine.currentAnnouncements().isEmpty)
            let counters = node.engine.currentAnnouncementCounters()
            #expect(counters.invalid == 1)
            #expect(counters.stored == 0 && counters.completed == 0 && counters.events == 0)
        }
        // Still relayed: the mesh cannot tell.
        #expect(!Support.announcementFrames(from: p1.link, to: p2.link).isEmpty)
        // And never sent on by a phone that refused it.
        h.advance(150)
        #expect(p2.engine.currentAnnouncementCounters().invalid == 1)
    }

    @Test func aTamperedPartIsDropped() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        try await phone.engine.start()
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.settle()

        var part = try #require(try Support.parts(id: 7, text: "Poarta 3 e deschisă", issuedAt: h.clock.now()).first)
        part[part.startIndex + 20] ^= 0x01 // one text bit
        raw.send(part: part)
        h.settle()
        #expect(phone.engine.currentAnnouncements().isEmpty)
        #expect(phone.engine.currentAnnouncementCounters().invalid == 1)
        #expect(phone.engine.currentAnnouncementCounters().stored == 0)
    }

    @Test func aFourPartAnnouncementIsShownOnlyOnceEveryPartArrived() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        try await phone.engine.start()
        let reader = AnnouncementEventReader(phone.engine)
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.settle()

        let parts = try Support.parts(id: 0x4444, text: AnnouncementFixtures.fourPartText, issuedAt: h.clock.now())
        #expect(parts.count == 4)
        for index in [0, 1, 3] { raw.send(part: parts[index]) }
        h.advance(5)
        #expect(phone.engine.currentAnnouncements().isEmpty)
        #expect(phone.engine.currentAnnouncementCounters().stored == 3)
        #expect(await reader.read().isEmpty)
        // An incomplete announcement is not passed on either.
        let link = try #require(phone.link.linkIDs(to: raw.link).first)
        #expect(phone.link.sentAnnouncementFrames(on: link).isEmpty)

        raw.send(part: parts[2])
        h.settle()
        let shown = try #require(phone.engine.currentAnnouncements().first)
        #expect(shown.text == AnnouncementFixtures.fourPartText)
        #expect(await reader.read() == [shown])
    }

    // MARK: Expiry and re-send bounds

    @Test func anExpiredAnnouncementLeavesTheListAndIsNoLongerSent() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let (o, p1, _) = try await line(h)
        let sent = try await o.engine.sendAnnouncement(text: "Pauză scurtă", kind: .information, validMinutes: 1)
        h.advance(10)
        #expect(p1.engine.currentAnnouncements() == [sent])

        h.advance(55) // past issuedAt + 60 s: the next tick prunes it
        #expect(p1.engine.currentAnnouncements().isEmpty)
        #expect(o.engine.currentAnnouncements().isEmpty)
        var iterator = p1.engine.announcements.makeAsyncIterator()
        #expect(await iterator.next() == [])

        let before = Support.announcementFrames(from: p1.link, to: o.link).count
        h.advance(300) // two re-send rounds
        #expect(Support.announcementFrames(from: p1.link, to: o.link).count == before)
        let late = h.makeNode("late")
        try await late.engine.start()
        h.network.connect(p1.link, late.link)
        h.settle()
        #expect(Support.announcementFrames(from: p1.link, to: late.link).isEmpty)
    }

    @Test func anAnnouncementLeavesTheListOnTimeWhileStopped() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let (o, p1, _) = try await line(h)
        let sent = try await o.engine.sendAnnouncement(text: "Pauză scurtă", kind: .information, validMinutes: 1)
        h.advance(10)
        #expect(p1.engine.currentAnnouncements() == [sent])
        var open = p1.engine.announcements.makeAsyncIterator()
        #expect(await open.next() == [sent])

        p1.engine.stop()
        h.advance(55) // past the expiry, with no tick and nobody reading
        // A stream opened before the stop gets the empty list from the expiry job.
        #expect(await open.next() == [])
        #expect(p1.engine.currentAnnouncements().isEmpty)
        var later = p1.engine.announcements.makeAsyncIterator()
        #expect(await later.next() == [])
    }

    @Test func aStreamOpenedAfterTheExpiryStartsEmptyEvenWithoutTheJob() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let o = h.makeNode("o")
        try await o.engine.start()
        #expect(o.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        o.engine.stop()
        let sent = try await o.engine.sendAnnouncement(text: "Pauză scurtă", kind: .information, validMinutes: 1)
        #expect(o.engine.currentAnnouncements() == [sent])
        var open = o.engine.announcements.makeAsyncIterator()
        #expect(await open.next() == [sent])

        // The wall clock moves without the scheduler (the phone slept): reads prune.
        h.clock.advance(by: 61)
        var later = o.engine.announcements.makeAsyncIterator()
        #expect(await later.next() == [])
        #expect(await open.next() == [])

        // Sent while stopped: the job armed by that publish drops it on time.
        let second = try await o.engine.sendAnnouncement(text: "Încă una", kind: .information, validMinutes: 1)
        #expect(await open.next() == [second])
        h.advance(61)
        #expect(await open.next() == [])
        // Starting again leaves the expiry job armed (the next publish re-times it);
        // the tick prunes as well.
        try await o.engine.start()
        let third = try await o.engine.sendAnnouncement(text: "A treia", kind: .information, validMinutes: 1)
        #expect(await open.next() == [third])
        h.advance(65)
        #expect(await open.next() == [])
    }

    @Test func reSendRoundsGoOutEveryTwoMinutesWithJitter() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        h.announcementJitter = 15
        let phone = h.makeNode("p")
        try await phone.engine.start()
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.settle()
        raw.send(part: try #require(try Support.parts(id: 1, issuedAt: h.clock.now()).first))
        h.settle()
        let link = try #require(phone.link.linkIDs(to: raw.link).first)
        #expect(phone.link.sentAnnouncementFrames(on: link).isEmpty) // a new part triggers nothing

        h.advance(134)
        #expect(phone.link.sentAnnouncementFrames(on: link).isEmpty)
        h.advance(1.5)
        #expect(phone.link.sentAnnouncementFrames(on: link).count == 1)
        h.advance(135)
        #expect(phone.link.sentAnnouncementFrames(on: link).count == 2)
        #expect(phone.engine.currentAnnouncementCounters().rounds == 2)
    }

    @Test func aRoundSendsOnlyTheNewestEightAndNotTwiceInAMinute() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        try await phone.engine.start()
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.settle()
        let start = h.clock.now()
        var allParts: [Data] = []
        for index in 0..<12 {
            let part = try #require(try Support.parts(id: UInt64(100 + index), issuedAt: start.addingTimeInterval(Double(index))).first)
            allParts.append(part)
        }
        h.advance(12)
        for part in allParts { raw.send(part: part) }
        h.settle()
        #expect(phone.engine.currentAnnouncements().count == 12)
        let link = try #require(phone.link.linkIDs(to: raw.link).first)
        #expect(phone.link.sentAnnouncementFrames(on: link).isEmpty)

        #expect(phone.engine.runAnnouncementRoundForTesting())
        let sent = phone.link.sentAnnouncementFrames(on: link)
        #expect(Set(sent.map { Support.id(of: $0.payload) }) == Set((104..<112).map(UInt64.init)))
        #expect(sent.map(\.payload) == Array(allParts[4...].reversed()))

        // Inside 60 s: skipped.
        h.advance(30)
        #expect(phone.engine.runAnnouncementRoundForTesting() == false)
        #expect(phone.engine.currentAnnouncementCounters().roundsSkipped == 1)
        #expect(phone.link.sentAnnouncementFrames(on: link).count == 8)
        h.advance(30)
        #expect(phone.engine.runAnnouncementRoundForTesting())
        #expect(phone.link.sentAnnouncementFrames(on: link).count == 16)

        // A part already held, in a fresh frame, triggers nothing.
        let sentBefore = phone.link.totalSentCount
        let countersBefore = phone.engine.currentAnnouncementCounters()
        raw.send(part: allParts[11])
        h.settle()
        #expect(phone.link.totalSentCount == sentBefore)
        #expect(phone.engine.currentAnnouncementCounters() == countersBefore)
        #expect(phone.engine.currentAnnouncements().count == 12)
    }

    @Test func aPartAlreadyHeldInAFreshFrameIsNeitherDeliveredNorRelayed() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        let next = h.makeNode("n")
        for node in [phone, next] { try await node.engine.start() }
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.network.connect(phone.link, next.link)
        h.settle()
        let part = try #require(try Support.parts(id: 9, issuedAt: h.clock.now()).first)
        raw.send(part: part)
        h.advance(1)
        #expect(Support.announcementFrames(from: phone.link, to: next.link).count == 1) // relayed once
        let duplicatesBefore = phone.engine.currentDiagnostics().framesDropped
        raw.send(part: part)
        h.advance(1)
        #expect(Support.announcementFrames(from: phone.link, to: next.link).count == 1)
        #expect(phone.engine.currentDiagnostics().framesDropped == duplicatesBefore)
        #expect(phone.engine.currentAnnouncementCounters().duplicates == 0) // never reached the engine
    }

    @Test func aNeighboursReSendLongAfterThePartArrivedIsNeitherDeliveredNorRelayed() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let phone = h.makeNode("p")
        let next = h.makeNode("n")
        for node in [phone, next] { try await node.engine.start() }
        let raw = RelayOnlyPhone(h, name: "raw")
        h.network.connect(raw.link, phone.link)
        h.network.connect(phone.link, next.link)
        h.settle()
        let part = try #require(try Support.parts(id: 10, issuedAt: h.clock.now(), validMinutes: 60).first)
        raw.send(part: part)
        h.advance(1)
        #expect(Support.announcementFrames(from: phone.link, to: next.link).count == 1)
        #expect(phone.engine.currentAnnouncements().count == 1)

        // A neighbour's round every 2 minutes or so, for over 11 minutes: twice past 300 s.
        for _ in 0..<5 {
            h.advance(140)
            raw.send(part: part)
            h.settle()
        }
        // Only the phone's own rounds went to `next`; nothing was relayed again.
        let toNext = Support.announcementFrames(from: phone.link, to: next.link)
        #expect(toNext.filter { $0.header.senderID != phone.engine.sessionID }.count == 1)
        #expect(phone.engine.currentAnnouncementCounters().duplicates == 0)
        #expect(next.engine.currentAnnouncementCounters().duplicates == 0)
        #expect(next.engine.currentAnnouncementCounters().completed == 1)
    }

    @Test func reSendRoundsNeverFloodTheMeshAgain() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let (o, p1, p2) = try await line(h)
        _ = try await o.engine.sendAnnouncement(text: "Ploaie la ora 20", kind: .weather, validMinutes: 60)
        h.advance(10)
        let relayedByP1 = Support.announcementFrames(from: p1.link, to: p2.link)
            .filter { $0.header.senderID == o.engine.sessionID }.count
        #expect(relayedByP1 == 1)

        h.advance(650) // five rounds on every phone, twice past 300 s
        #expect(Support.announcementFrames(from: p1.link, to: p2.link)
            .filter { $0.header.senderID == o.engine.sessionID }.count == relayedByP1)
        #expect(Support.announcementFrames(from: p2.link, to: p1.link)
            .filter { $0.header.senderID != p2.engine.sessionID }.isEmpty)
        for node in [o, p1, p2] {
            #expect(node.engine.currentAnnouncementCounters().duplicates == 0)
            #expect(node.engine.currentAnnouncementCounters().rounds >= 5)
        }
    }

    // MARK: Through the backend

    @Test func anAnnouncementKnownOnlyToTheBackendReachesAPhoneWithoutInternet() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let online = h.makeNode("online", venue: true)
        let offline = h.makeNode("offline")
        let venue = try #require(online.venue)
        let atOnline = AnnouncementEventReader(online.engine)
        let atOffline = AnnouncementEventReader(offline.engine)
        try await offline.engine.start()
        try await online.engine.start()
        h.network.connect(online.link, offline.link)
        // The first fetch (empty) runs in a task: settled here with the link up, so the
        // announcement below can only come with a later fetch, over a link already ready.
        await h.settleAsync()
        #expect(venue.calls(.announcements).count == 1)
        #expect(Support.announcementFrames(from: online.link, to: offline.link).isEmpty)

        let parts = try Support.parts(id: 0xb4c0, text: AnnouncementFixtures.fourPartText, issuedAt: h.clock.now())
        venue.announcementsAnswer = [parts]
        await h.advanceAsync(31) // the next fetch, well before the first re-send round
        #expect(venue.calls(.announcements).count == 2)
        let shown = try #require(online.engine.currentAnnouncements().first)
        #expect(shown.text == AnnouncementFixtures.fourPartText)
        #expect(await atOnline.read() == [shown])
        #expect(offline.engine.currentAnnouncements() == [shown])
        #expect(await atOffline.read() == [shown])
        #expect(offline.venue == nil)
        // The fresh parts went out at once, each exactly once, and nothing else.
        #expect(Support.announcementFrames(from: online.link, to: offline.link).map(\.payload) == parts)

        // A phone without internet that links later gets them from the link-up catch-up.
        let late = h.makeNode("late")
        try await late.engine.start()
        h.network.connect(online.link, late.link)
        h.settle()
        #expect(late.engine.currentAnnouncements() == [shown])
        #expect(Support.announcementFrames(from: online.link, to: late.link).map(\.payload) == parts)

        // The next fetch brings the same parts: nothing new goes out.
        await h.advanceAsync(31)
        #expect(venue.calls(.announcements).count == 3)
        #expect(Support.announcementFrames(from: online.link, to: offline.link).count == parts.count)
        #expect(Support.announcementFrames(from: online.link, to: late.link).count == parts.count)
        #expect(online.engine.currentAnnouncementCounters().duplicates == parts.count)
        // And nothing the backend sent unsigned or forged is shown.
        venue.announcementsAnswer = [try Support.parts(id: 0xbad, issuedAt: h.clock.now(), code: Support.otherCode)]
        await h.advanceAsync(31)
        #expect(online.engine.currentAnnouncements() == [shown])
        #expect(online.engine.currentAnnouncementCounters().invalid == 1)
    }

    @Test func theOrganizerUploadsWhatItSends() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let o = h.makeNode("o", venue: true)
        try await o.engine.start()
        #expect(o.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let sent = try await o.engine.sendAnnouncement(text: AnnouncementFixtures.fourPartText, kind: .information, validMinutes: 90)
        await h.settleAsync()
        let venue = try #require(o.venue)
        let upload = try #require(venue.calls(.publish).first)
        #expect(upload.parts.count == 4)
        #expect(upload.parts.allSatisfy { AnnouncementCodec.decodePart($0, key: AnnouncementFixtures.key)?.id == sent.id })
        #expect(venue.calls(.publish).count == 1)
    }

    // MARK: Never a group packet

    @Test func theBridgeNeverUploadsAnAnnouncement() async throws {
        let h = EngineHarness(configuration: Support.configuration)
        let o = h.makeNode("o", internet: true)
        let bridge = h.makeNode("b", internet: true)
        _ = o.engine.createGroup()
        _ = bridge.engine.createGroup()
        for node in [o, bridge] { try await node.engine.start() }
        h.network.connect(o.link, bridge.link)
        await h.settleAsync()
        #expect(o.engine.unlockOrganizer(code: AnnouncementFixtures.code))
        let droppedBefore = bridge.engine.currentInternetStatus()?.counters.dropped
        let bridgedBefore = bridge.engine.currentInternetStatus()?.counters.bridged
        let sent = try await o.engine.sendAnnouncement(text: "Ultimul autobuz pleacă la 02:00", kind: .scheduleChange, validMinutes: 60)
        await h.settleAsync()
        // Nothing was offered for upload: not even counted as dropped.
        #expect(bridge.engine.currentInternetStatus()?.counters.dropped == droppedBefore)
        #expect(bridge.engine.currentInternetStatus()?.counters.bridged == bridgedBefore)
        await h.advanceAsync(10)
        #expect(bridge.engine.currentAnnouncements() == [sent])

        let uploaded = h.internet.allPackets
        #expect(!uploaded.isEmpty)
        for stored in uploaded {
            let frame = try InternetPacket.decode(stored.packet).frame
            #expect(frame.header.type.isGroupFrame)
        }
        // An announcement frame never decodes as an internet packet either.
        let header = MeshFrameHeader(type: .announcement, ttl: 0, sentAtMillis: h.nowMillis, payloadLength: 90, senderID: SessionID(rawValue: 1))
        let frame = MeshFrame(header: header, payload: Data(repeating: 1, count: 90))
        #expect(throws: InternetPacket.DecodeError.notAGroupFrame) {
            try InternetPacket.decode(InternetPacket.encode(frame: frame, bridged: true))
        }
    }
}
