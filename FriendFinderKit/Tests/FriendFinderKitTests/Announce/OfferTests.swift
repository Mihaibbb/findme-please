import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct OfferTests {
    typealias F = AnnouncementFixtures

    private let venueID = "a000000000000002"

    private func announcement(
        _ text: String, kind: AnnouncementKind = .information, id: UInt64 = 7,
        issuedAt: Date = F.base, validMinutes: Int = 60
    ) -> Announcement {
        Announcement(
            id: id, kind: kind, text: text, issuedAt: issuedAt,
            expiresAt: issuedAt.addingTimeInterval(TimeInterval(validMinutes) * 60)
        )
    }

    // MARK: Valid lines

    @Test func readsTheSpecificationVectors() throws {
        let vectors: [(String, Offer.Place, Int, Int?)] = [
            ("@o1;p:a000000000000002;15;-", .venue(id: "a000000000000002"), 15, nil),
            ("@o1;p:a000000000000002;30;g4", .venue(id: "a000000000000002"), 30, 4),
            ("@o1;t:Standul de la intrare;60;-", .label("Standul de la intrare"), 60, nil),
            ("@o1;-;120;g20", .unspecified, 120, 20),
            ("@o1;t:Bere ă ș ț 🍺;1;g2", .label("Bere ă ș ț 🍺"), 1, 2),
        ]
        for (line, place, minutes, group) in vectors {
            let parsed = try #require(Offer.parse(line: line), "\(line)")
            #expect(parsed == Offer.Line(place: place, minutes: minutes, groupMinimum: group), "\(line)")
            #expect(Offer.machineLine(parsed) == line, "\(line)")
        }
    }

    @Test func readsAnOfferFromAnAnnouncement() throws {
        let text = "@o1;p:\(venueID);15;-\n  2 la 1 la bere, la Bar Universitate.  "
        let offer = try #require(Offer.parse(announcement(text, id: 0xAB)))
        #expect(offer.id == 0xAB)
        #expect(offer.idHex == "00000000000000ab")
        #expect(offer.place == .venue(id: venueID))
        #expect(offer.text == "2 la 1 la bere, la Bar Universitate.")
        #expect(offer.minutes == 15)
        #expect(offer.groupMinimum == nil)
        #expect(!offer.isGroupOffer)
        #expect(offer.issuedAt == F.base)
        #expect(offer.expiresAt == F.base.addingTimeInterval(15 * 60))
    }

    @Test func aGroupOfferKeepsItsMinimum() throws {
        let offer = try #require(Offer.parse(announcement("@o1;p:\(venueID);30;g4\n4 beri la prețul a 3.")))
        #expect(offer.isGroupOffer)
        #expect(offer.groupMinimum == 4)
        #expect(offer.groupFit(groupSize: 4) == .fits(minimum: 4))
        #expect(offer.groupFit(groupSize: 9) == .fits(minimum: 4))
        #expect(offer.groupFit(groupSize: 3) == .needsMore(1))
        #expect(offer.groupFit(groupSize: 1) == .needsMore(3))
    }

    @Test func anOfferForAnyoneFitsEveryGroup() throws {
        let offer = try #require(Offer.parse(announcement("@o1;-;15;-\n2 la 1.")))
        #expect(offer.groupFit(groupSize: 1) == .anyone)
        #expect(offer.groupFit(groupSize: 12) == .anyone)
    }

    // MARK: Validity

    @Test func validityCountsFromTheSignedTimeAndEndsExactly() throws {
        let offer = try #require(Offer.parse(announcement("@o1;-;15;-\nOfertă.")))
        let end = F.base.addingTimeInterval(15 * 60)
        #expect(offer.isValid(at: F.base))
        #expect(offer.isValid(at: end.addingTimeInterval(-0.001)))
        #expect(!offer.isValid(at: end))
        #expect(!offer.isValid(at: end.addingTimeInterval(1)))
        #expect(offer.remaining(at: F.base) == 900)
        #expect(offer.remaining(at: end.addingTimeInterval(-1)) == 1)
        #expect(offer.remaining(at: end) == 0)
        #expect(offer.remaining(at: end.addingTimeInterval(60)) == 0)
    }

    @Test func aPhoneAheadOfTheOrganizerNeverShowsALongerCountdown() throws {
        let offer = try #require(Offer.parse(announcement("@o1;-;15;-\nOfertă.")))
        // 100 s before the signed time: valid (the 120 s tolerance), but at most 15 minutes left.
        let early = F.base.addingTimeInterval(-100)
        #expect(offer.isValid(at: early))
        #expect(offer.remaining(at: early) == 900)
        #expect(!offer.isValid(at: F.base.addingTimeInterval(-121)))
    }

    @Test func theAnnouncementEndingFirstEndsTheOffer() throws {
        // The line asks for 60 minutes, the announcement itself lasts 20.
        let offer = try #require(Offer.parse(announcement("@o1;-;60;-\nOfertă.", validMinutes: 20)))
        #expect(offer.expiresAt == F.base.addingTimeInterval(20 * 60))
        #expect(offer.isValid(at: F.base.addingTimeInterval(19 * 60)))
        #expect(!offer.isValid(at: F.base.addingTimeInterval(20 * 60)))
    }

    @Test func theLineEndingFirstEndsTheOffer() throws {
        let offer = try #require(Offer.parse(announcement("@o1;-;15;-\nOfertă.", validMinutes: 180)))
        #expect(offer.expiresAt == F.base.addingTimeInterval(15 * 60))
    }

    @Test func validListsOnlyLiveOffersNewestFirst() {
        let old = announcement("@o1;-;15;-\nVeche.", id: 1, issuedAt: F.base.addingTimeInterval(-20 * 60))
        let first = announcement("@o1;-;30;-\nPrima.", id: 2, issuedAt: F.base.addingTimeInterval(-10 * 60))
        let second = announcement("@o1;-;30;-\nA doua.", id: 3, issuedAt: F.base)
        let plain = announcement("Un anunț obișnuit.", id: 4)
        let list = Offer.valid(in: [old, first, plain, second], at: F.base)
        #expect(list.map(\.id) == [3, 2])
        // Later, the first one has ended too.
        #expect(Offer.valid(in: [old, first, plain, second], at: F.base.addingTimeInterval(21 * 60)).map(\.id) == [3])
        #expect(Offer.valid(in: [old, first, plain, second], at: F.base.addingTimeInterval(31 * 60)).isEmpty)
    }

    // MARK: Rejected

    @Test func rejectsMalformedLines() {
        let lines = [
            "",
            "@o1",
            "@o1;-;15",                          // three fields
            "@o1;-;15;-;",                       // five fields
            "@o1;-;15;-;g4",
            "@o2;-;15;-",                        // other version
            "@O1;-;15;-",
            "o1;-;15;-",
            "@p1;-;15;-",
            "@o1;;15;-",                         // empty place
            "@o1;x;15;-",                        // place without p: or t:
            "@o1;p:;15;-",
            "@o1;p:A000000000000002;15;-",       // upper-case hex
            "@o1;p:a00000000000000;15;-",        // 15 characters
            "@o1;p:a0000000000000022;15;-",      // 17 characters
            "@o1;p:g000000000000002;15;-",       // not hex
            "@o1;t:;15;-",                       // empty label
            "@o1;t: Bar;15;-",                   // space at the start
            "@o1;t:Bar ;15;-",                   // space at the end
            "@o1;t:Bar\u{07};15;-",              // control character
            "@o1;-;0;-",                         // minutes out of range
            "@o1;-;121;-",
            "@o1;-;-5;-",
            "@o1;-;+5;-",
            "@o1;-;015;-",                       // leading zero
            "@o1;-;1 5;-",
            "@o1;-;١٥;-",                        // non-ASCII digits
            "@o1;-;15;g",                        // group without a size
            "@o1;-;15;g1",                       // group of one is no group
            "@o1;-;15;g21",
            "@o1;-;15;g04",
            "@o1;-;15;G4",
            "@o1;-;15;4",
            "@o1;-;15;g４",                      // full-width digit
            "@o1;-;15;x",
            "@o1;-;15;-\r",                      // a line ending in a carriage return
        ]
        for line in lines {
            #expect(Offer.parse(line: line) == nil, "\(line.debugDescription)")
        }
    }

    @Test func rejectsAnOversizedLine() {
        let longest = String(repeating: "a", count: Offer.maximumLabelBytes)
        let atLimit = "@o1;t:\(longest);120;g20"
        #expect(atLimit.utf8.count <= Offer.maximumLineBytes)
        #expect(Offer.parse(line: atLimit) != nil)
        // One byte too many in the label.
        #expect(Offer.parse(line: "@o1;t:\(longest)a;120;g20") == nil)
        // The label is counted in bytes: 13 two-byte letters are 26 bytes.
        #expect(Offer.parse(line: "@o1;t:" + String(repeating: "ă", count: 13) + ";15;-") == nil)
        #expect(Offer.parse(line: "@o1;t:" + String(repeating: "ă", count: 12) + ";15;-") != nil)
        // A whole line over 64 bytes, whatever the cause.
        #expect(Offer.parse(line: "@o1;-;15;-" + String(repeating: " ", count: 60)) == nil)
    }

    @Test func rejectsWhenTheOfferIsNotAnOffer() {
        let line = "@o1;-;15;-\nOfertă."
        // Only an announcement of kind information carries an offer.
        for kind in [AnnouncementKind.scheduleChange, .weather, .urgent] {
            #expect(Offer.parse(announcement(line, kind: kind)) == nil, "\(kind)")
        }
        #expect(Offer.parse(announcement(line)) != nil)
        // No human text: nothing to show.
        #expect(Offer.parse(announcement("@o1;-;15;-")) == nil)
        #expect(Offer.parse(announcement("@o1;-;15;-\n")) == nil)
        #expect(Offer.parse(announcement("@o1;-;15;-\n  \n ")) == nil)
        // The line must open the text.
        #expect(Offer.parse(announcement("Ofertă\n@o1;-;15;-")) == nil)
        #expect(Offer.parse(announcement(" @o1;-;15;-\nOfertă.")) == nil)
        // A line ending in CR LF is one grapheme with its newline, so the text has no first line.
        #expect(Offer.parse(announcement("@o1;-;15;-\r\nOfertă.")) == nil)
    }

    @Test func anUnknownVersionIsAnOrdinaryAnnouncement() {
        // An older build, or a newer line this build does not know: not an offer, the text is
        // left whole for the announcements list.
        for text in ["@o2;-;15;-\nOfertă.", "@o1;-;15;-;extra\nOfertă.", "@o9;p:a000000000000002;15;g4\nOfertă."] {
            let plain = announcement(text)
            #expect(Offer.parse(plain) == nil, "\(text.debugDescription)")
            #expect(plain.text == text)
            #expect(Offer.valid(in: [plain], at: F.base).isEmpty)
        }
    }

    // MARK: Writing

    @Test func writesOnlyLinesItCanReadBack() {
        let bad: [Offer.Line] = [
            Offer.Line(place: .venue(id: "ABC"), minutes: 15, groupMinimum: nil),
            Offer.Line(place: .label(""), minutes: 15, groupMinimum: nil),
            Offer.Line(place: .label("a;b"), minutes: 15, groupMinimum: nil),
            Offer.Line(place: .label(" a"), minutes: 15, groupMinimum: nil),
            Offer.Line(place: .label(String(repeating: "a", count: 25)), minutes: 15, groupMinimum: nil),
            Offer.Line(place: .unspecified, minutes: 0, groupMinimum: nil),
            Offer.Line(place: .unspecified, minutes: 121, groupMinimum: nil),
            Offer.Line(place: .unspecified, minutes: 15, groupMinimum: 1),
            Offer.Line(place: .unspecified, minutes: 15, groupMinimum: 21),
        ]
        for line in bad { #expect(Offer.machineLine(line) == nil, "\(line)") }
        for minutes in Offer.minutesRange {
            let groups: [Int?] = [nil] + Offer.groupMinimumRange.map { Optional($0) }
            for group in groups {
                let line = Offer.Line(place: .venue(id: venueID), minutes: minutes, groupMinimum: group)
                let text = Offer.machineLine(line)
                #expect(text != nil)
                #expect(text.flatMap { Offer.parse(line: $0) } == line)
            }
        }
    }

    @Test func buildsTheAnnouncementText() {
        let line = Offer.Line(place: .venue(id: venueID), minutes: 15, groupMinimum: 4)
        #expect(Offer.announcementText(line, humanText: "  4 beri la prețul a 3.\n") == "@o1;p:a000000000000002;15;g4\n4 beri la prețul a 3.")
        #expect(Offer.announcementText(line, humanText: "   ") == nil)
    }

    // MARK: Through the signed path

    @Test func anOfferTravelsAsASignedAnnouncement() throws {
        let line = Offer.Line(place: .venue(id: venueID), minutes: 15, groupMinimum: 4)
        let text = try #require(Offer.announcementText(line, humanText: "4 beri la prețul a 3 pentru grupul tău."))
        let parts = try F.decodedParts(id: 0x0F0F, kind: .information, text: text, validMinutes: 15)
        var store = AnnouncementStore()
        var completed: Announcement?
        for part in parts {
            if case let .completed(announcement) = store.accept(part, now: F.base) { completed = announcement }
        }
        let announcement = try #require(completed)
        let offer = try #require(Offer.parse(announcement))
        #expect(offer.place == .venue(id: venueID))
        #expect(offer.groupMinimum == 4)
        #expect(offer.text == "4 beri la prețul a 3 pentru grupul tău.")
        #expect(offer.expiresAt == F.base.addingTimeInterval(15 * 60))
        #expect(Offer.valid(in: store.active(at: F.base), at: F.base).map(\.id) == [0x0F0F])
        #expect(Offer.valid(in: store.active(at: F.base.addingTimeInterval(14 * 60 + 59)), at: F.base.addingTimeInterval(14 * 60 + 59)).count == 1)
        #expect(store.active(at: F.base.addingTimeInterval(15 * 60)).isEmpty)
    }

    @Test func aTamperedOfferIsNotAccepted() throws {
        // Changing a byte of the signed text breaks the signature, so no offer is ever read.
        let text = "@o1;-;15;-\n2 la 1."
        var raw = try AnnouncementCodec.makeParts(
            id: 5, kind: .information, text: text, issuedAt: F.base, validMinutes: 15, credentials: F.credentials
        )
        #expect(raw.count == 1)
        raw[0][raw[0].count - 70] ^= 0x01
        #expect(AnnouncementCodec.decodePart(raw[0], key: F.key) == nil)
    }
}

@Suite struct HourlyCapTests {
    private let start = Date(timeIntervalSince1970: 1_797_076_800)

    @Test func allowsTheLimitThenRefuses() {
        var cap = HourlyCap(limit: 3)
        #expect(cap.remaining(at: start) == 3)
        for index in 0..<3 {
            let allowed = cap.use(at: start.addingTimeInterval(TimeInterval(index) * 60))
            #expect(allowed)
        }
        #expect(cap.remaining(at: start.addingTimeInterval(180)) == 0)
        let refused = cap.use(at: start.addingTimeInterval(180))
        #expect(!refused)
        #expect(cap.times.count == 3)
    }

    @Test func aUseLeavesTheWindowExactlyAnHourLater() {
        var cap = HourlyCap(limit: 4)
        for minute in [0, 10, 20, 30] {
            let allowed = cap.use(at: start.addingTimeInterval(TimeInterval(minute) * 60))
            #expect(allowed)
        }
        #expect(cap.nextAvailable(after: start.addingTimeInterval(40 * 60)) == start.addingTimeInterval(3600))
        let early = cap.use(at: start.addingTimeInterval(3599))
        #expect(!early)
        #expect(cap.remaining(at: start.addingTimeInterval(3600)) == 1)
        let onTime = cap.use(at: start.addingTimeInterval(3600))
        #expect(onTime)
        // The one of minute 10 is the next to leave.
        #expect(cap.nextAvailable(after: start.addingTimeInterval(3601)) == start.addingTimeInterval(70 * 60))
    }

    @Test func nextAvailableIsNowWhileOneIsLeft() {
        var cap = HourlyCap(limit: 2)
        cap.use(at: start)
        let now = start.addingTimeInterval(5)
        #expect(cap.nextAvailable(after: now) == now)
    }

    @Test func setTheClockBackDoesNotClearTheCap() {
        var cap = HourlyCap(limit: 1)
        let first = cap.use(at: start)
        #expect(first)
        let again = cap.use(at: start.addingTimeInterval(-3 * 3600))
        #expect(!again)
        #expect(cap.remaining(at: start.addingTimeInterval(-3 * 3600)) == 0)
    }

    @Test func rebuildsFromStoredTimes() {
        let stored = [start.addingTimeInterval(1000), start, start.addingTimeInterval(-7200)]
        let cap = HourlyCap(limit: 3, times: stored)
        #expect(cap.remaining(at: start.addingTimeInterval(1500)) == 1)
        #expect(cap.times.first == start.addingTimeInterval(-7200))
    }
}
