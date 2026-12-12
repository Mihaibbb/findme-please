import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct AnnouncementStoreTests {
    typealias F = AnnouncementFixtures

    private func decode(_ bytes: Data) -> AnnouncementPart {
        AnnouncementCodec.decodePart(bytes, key: F.key)!
    }

    private func completedText(_ result: AnnouncementStore.AcceptResult) -> String? {
        if case .completed(let announcement) = result { return announcement.text }
        return nil
    }

    @Test func completesOutOfOrder() throws {
        let clock = ManualWallClock(F.base)
        let parts = try F.decodedParts(id: 9, kind: .scheduleChange, text: F.fourPartText, validMinutes: 45)
        #expect(parts.count == 4)
        var store = AnnouncementStore()

        #expect(store.accept(parts[3], now: clock.now()) == .stored)
        #expect(store.accept(parts[1], now: clock.now()) == .stored)
        #expect(store.accept(parts[0], now: clock.now()) == .stored)
        #expect(store.active(at: clock.now()).isEmpty)
        #expect(store.rawParts(at: clock.now()).isEmpty)

        let result = store.accept(parts[2], now: clock.now())
        let expected = Announcement(
            id: 9, kind: .scheduleChange, text: F.fourPartText,
            issuedAt: F.base, expiresAt: F.base.addingTimeInterval(45 * 60)
        )
        #expect(result == .completed(expected))
        #expect(store.active(at: clock.now()) == [expected])
        #expect(expected.idHex == "0000000000000009")
    }

    @Test func duplicatesChangeNothing() throws {
        let now = F.base
        let parts = try F.decodedParts(id: 10, text: F.fourPartText)
        var store = AnnouncementStore()
        #expect(store.accept(parts[0], now: now) == .stored)
        #expect(store.accept(parts[0], now: now) == .duplicate)
        for part in parts.dropFirst() { _ = store.accept(part, now: now) }
        #expect(store.active(at: now).count == 1)
        for part in parts {
            #expect(store.accept(part, now: now) == .duplicate)
        }
        // The same content signed again (CryptoKit signatures may differ) is a duplicate too,
        // and the bytes that came in first are kept.
        let resigned = try F.decodedParts(id: 10, text: F.fourPartText)
        for part in resigned {
            #expect(store.accept(part, now: now) == .duplicate)
        }
        #expect(store.rawParts(at: now) == [parts.map(\.rawValue)])
    }

    @Test func aDisagreeingPartIsRejectedAndDoesNotPoison() throws {
        let now = F.base
        let parts = try F.decodedParts(id: 11, kind: .weather, text: F.fourPartText)
        var store = AnnouncementStore()
        #expect(store.accept(parts[0], now: now) == .stored)

        // Same ID, validly signed, but another kind / validity / time / count / text.
        let otherKind = try F.decodedParts(id: 11, kind: .urgent, text: F.fourPartText)
        let otherMinutes = try F.decodedParts(id: 11, kind: .weather, text: F.fourPartText, validMinutes: 61)
        let otherTime = try F.decodedParts(id: 11, kind: .weather, text: F.fourPartText,
                                           issuedAt: F.base.addingTimeInterval(1))
        let otherCount = try F.decodedParts(id: 11, kind: .weather, text: "Short")
        let otherText = try F.decodedParts(id: 11, kind: .weather, text: "Z" + F.fourPartText.dropFirst())
        #expect(store.accept(otherKind[1], now: now) == .rejected(.inconsistent))
        #expect(store.accept(otherMinutes[1], now: now) == .rejected(.inconsistent))
        #expect(store.accept(otherTime[1], now: now) == .rejected(.inconsistent))
        #expect(store.accept(otherCount[0], now: now) == .rejected(.inconsistent))
        #expect(store.accept(otherText[0], now: now) == .rejected(.inconsistent))

        #expect(store.accept(parts[1], now: now) == .stored)
        #expect(store.accept(parts[2], now: now) == .stored)
        #expect(completedText(store.accept(parts[3], now: now)) == F.fourPartText)
        #expect(store.rawParts(at: now) == [parts.map(\.rawValue)])
    }

    @Test func expiryWithAManualClock() throws {
        let clock = ManualWallClock(F.base)
        let parts = try F.decodedParts(id: 12, text: "Ploaie la 20:00", validMinutes: 10)
        var store = AnnouncementStore()

        clock.advance(by: 10 * 60)
        #expect(store.accept(parts[0], now: clock.now()) == .rejected(.expired))
        #expect(store.count == 0)

        clock.set(F.base.addingTimeInterval(10 * 60 - 1))
        #expect(completedText(store.accept(parts[0], now: clock.now())) == "Ploaie la 20:00")
        #expect(store.active(at: clock.now()).count == 1)

        clock.advance(by: 1)
        #expect(store.active(at: clock.now()).isEmpty)
        #expect(store.rawParts(at: clock.now()).isEmpty)
        #expect(store.count == 1)
        store.prune(now: clock.now())
        #expect(store.count == 0)
    }

    @Test func incompleteAnnouncementsArePrunedToo() throws {
        let parts = try F.decodedParts(id: 13, text: F.fourPartText, validMinutes: 5)
        var store = AnnouncementStore()
        #expect(store.accept(parts[0], now: F.base) == .stored)
        store.prune(now: F.base.addingTimeInterval(5 * 60 - 1))
        #expect(store.count == 1)
        store.prune(now: F.base.addingTimeInterval(5 * 60))
        #expect(store.count == 0)
    }

    @Test func futureRuleWithAManualClock() throws {
        let clock = ManualWallClock(F.base)
        let tooEarly = try F.decodedParts(id: 14, text: "Later", issuedAt: F.base.addingTimeInterval(121))
        let justInTime = try F.decodedParts(id: 15, text: "Soon", issuedAt: F.base.addingTimeInterval(120))
        var store = AnnouncementStore()

        #expect(store.accept(tooEarly[0], now: clock.now()) == .rejected(.issuedInFuture))
        #expect(completedText(store.accept(justInTime[0], now: clock.now())) == "Soon")
        #expect(store.active(at: clock.now()).map(\.text) == ["Soon"])
        #expect(store.active(at: clock.now().addingTimeInterval(-1)).isEmpty)

        clock.advance(by: 1)
        #expect(completedText(store.accept(tooEarly[0], now: clock.now())) == "Later")
    }

    @Test func announcementValidity() {
        let announcement = Announcement(
            id: 1, kind: .information, text: "x", issuedAt: F.base, expiresAt: F.base.addingTimeInterval(60)
        )
        #expect(!announcement.isValid(at: F.base.addingTimeInterval(-121)))
        #expect(announcement.isValid(at: F.base.addingTimeInterval(-120)))
        #expect(announcement.isValid(at: F.base.addingTimeInterval(59)))
        #expect(!announcement.isValid(at: F.base.addingTimeInterval(60)))
    }

    @Test func capEvictsTheOldest() throws {
        let now = F.base.addingTimeInterval(100)
        var store = AnnouncementStore()
        #expect(store.capacity == 32)
        for index in 0..<32 {
            let part = try F.decodedParts(id: UInt64(100 + index), text: "n\(index)",
                                          issuedAt: F.base.addingTimeInterval(Double(index)))[0]
            #expect(completedText(store.accept(part, now: now)) == "n\(index)")
        }
        #expect(store.count == 32)

        let older = try F.decodedParts(id: 99, text: "older", issuedAt: F.base.addingTimeInterval(-1))[0]
        #expect(store.accept(older, now: now) == .rejected(.evicted))
        #expect(store.count == 32)

        let newer = try F.decodedParts(id: 200, text: "newer", issuedAt: F.base.addingTimeInterval(50))[0]
        #expect(completedText(store.accept(newer, now: now)) == "newer")
        #expect(store.count == 32)
        let ids = Set(store.active(at: now).map(\.id))
        #expect(!ids.contains(100))
        #expect(ids.contains(101))
        #expect(ids.contains(200))

        // An expired entry makes room before anything is evicted.
        let shortLived = try F.decodedParts(id: 300, text: "short", issuedAt: F.base.addingTimeInterval(90),
                                            validMinutes: 1)[0]
        var small = AnnouncementStore(capacity: 2)
        #expect(small.accept(shortLived, now: now) != .rejected(.evicted))
        let a = try F.decodedParts(id: 301, text: "a", issuedAt: F.base)[0]
        #expect(small.accept(a, now: now) != .rejected(.evicted))
        let b = try F.decodedParts(id: 302, text: "b", issuedAt: F.base)[0]
        #expect(small.accept(b, now: now.addingTimeInterval(60)) != .rejected(.evicted))
        #expect(Set(small.active(at: now.addingTimeInterval(60)).map(\.id)) == [301, 302])
    }

    @Test func rawPartsAreExactlyTheBytesThatCameIn() throws {
        let raw = try AnnouncementCodec.makeParts(
            id: 20, kind: .weather, text: F.fourPartText, issuedAt: F.base, validMinutes: 60, credentials: F.credentials
        )
        var store = AnnouncementStore()
        // Received as slices with a non-zero start index, out of order.
        for index in [2, 0, 3, 1] {
            _ = store.accept(AnnouncementCodec.decodePart(raw[index].offsetSlice, key: F.key)!, now: F.base)
        }
        _ = store.accept(decode(F.nodeSignedPart), now: F.base)
        let stored = store.rawParts(at: F.base)
        #expect(stored.count == 2)
        #expect(stored.contains(raw))
        #expect(stored.contains([F.nodeSignedPart]))
    }

    @Test func activeIsNewestFirst() throws {
        var store = AnnouncementStore()
        let now = F.base.addingTimeInterval(100)
        let order: [(UInt64, Double)] = [(1, 10), (2, 30), (3, 20), (5, 30), (4, 0)]
        for (id, offset) in order {
            let part = try F.decodedParts(id: id, text: "t\(id)", issuedAt: F.base.addingTimeInterval(offset))[0]
            _ = store.accept(part, now: now)
        }
        #expect(store.active(at: now).map(\.id) == [5, 2, 3, 1, 4])
        #expect(store.rawParts(at: now).map { decode($0[0]).id } == [5, 2, 3, 1, 4])
    }

    @Test func invalidUTF8OnceCompleteIsRejected() {
        // Each slice is signed; together they are not UTF-8 (a lead byte followed by ASCII).
        let first = decode(F.craftedPart(id: 30, index: 0, count: 2, text: Data([0xC4])))
        let second = decode(F.craftedPart(id: 30, index: 1, count: 2, text: Data([0x41])))
        var store = AnnouncementStore()
        #expect(store.accept(first, now: F.base) == .stored)
        #expect(store.accept(second, now: F.base) == .rejected(.invalidText))
        #expect(store.accept(second, now: F.base) == .rejected(.invalidText))
        #expect(store.active(at: F.base).isEmpty)
        #expect(store.rawParts(at: F.base).isEmpty)

        // A character split across parts is fine as long as the joined text is valid.
        let splitA = decode(F.craftedPart(id: 31, index: 0, count: 2, text: Data([0x41, 0xC4])))
        let splitB = decode(F.craftedPart(id: 31, index: 1, count: 2, text: Data([0x83])))
        #expect(store.accept(splitB, now: F.base) == .stored)
        #expect(completedText(store.accept(splitA, now: F.base)) == "Aă")
    }
}
