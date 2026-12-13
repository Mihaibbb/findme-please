import Foundation

// Offers: "2 la 1 la standul X în următoarele 15 minute", sent by the organizer as an ordinary
// signed announcement (docs/WIRE_FORMAT.md, section 20). There is no new frame: the offer is one
// machine line at the start of the announcement's text, `@o1;<place>;<minutes>;<group>`, then a
// newline and the human text. The announcement's signature covers it, so nobody can fake an
// offer, and a phone that does not know `@o1` shows the announcement as plain text.
//
// This file only reads and writes the line and decides whether an offer is valid at a moment.
// Where the phone is, whether it is near the place and how often it may be told is the app's.

/// One offer, read from a verified announcement.
public struct Offer: Sendable, Equatable, Identifiable {
    /// Where the offer is.
    public enum Place: Sendable, Equatable {
        /// A place of the venue, by `Place.id` (16 lowercase hex characters).
        case venue(id: String)
        /// A few words the organizer typed ("Standul de la intrare").
        case label(String)
        /// The text says where, or it does not matter.
        case unspecified
    }

    /// How an offer for a group stands against the size of this phone's group.
    public enum GroupFit: Sendable, Equatable {
        /// Not a group offer: it is for anyone.
        case anyone
        /// A group offer and this group is big enough.
        case fits(minimum: Int)
        /// A group offer and this many more people are needed.
        case needsMore(Int)
    }

    /// The marker and version that open the machine line.
    public static let marker = "@o1"
    /// Minutes of validity a line may carry.
    public static let minutesRange = 1...120
    /// Minimum group size a group offer may ask for.
    public static let groupMinimumRange = 2...20
    /// The longest a free-text place may be, in UTF-8 bytes.
    public static let maximumLabelBytes = 24
    /// The longest the whole machine line may be, in UTF-8 bytes.
    public static let maximumLineBytes = 64

    /// The id of the announcement that carries the offer.
    public let id: UInt64
    public let place: Place
    /// What the offer is, for people: everything after the machine line, trimmed. Never empty.
    public let text: String
    /// Minutes the line asks for, counted from `issuedAt`.
    public let minutes: Int
    /// The group size a group offer asks for; `nil` when the offer is for anyone.
    public let groupMinimum: Int?
    /// When the organizer signed the announcement.
    public let issuedAt: Date
    /// The earlier of `issuedAt` plus `minutes` and the end of the announcement itself.
    public let expiresAt: Date

    public init(
        id: UInt64, place: Place, text: String, minutes: Int, groupMinimum: Int?,
        issuedAt: Date, expiresAt: Date
    ) {
        self.id = id
        self.place = place
        self.text = text
        self.minutes = minutes
        self.groupMinimum = groupMinimum
        self.issuedAt = issuedAt
        self.expiresAt = expiresAt
    }

    /// `id` as 16 lowercase hex characters, as for the announcement.
    public var idHex: String { id.hexString }

    /// Whether the offer is for a group.
    public var isGroupOffer: Bool { groupMinimum != nil }

    /// Whether to show the offer at `date`: from 120 s before `issuedAt` (clock skew, as for an
    /// announcement) up to, but not including, `expiresAt`.
    public func isValid(at date: Date) -> Bool {
        date >= issuedAt.addingTimeInterval(-Announcement.clockSkewTolerance) && date < expiresAt
    }

    /// Seconds left at `date`, never more than the minutes the line asks for (a clock a little
    /// ahead of the organizer's must not show a longer countdown than the offer lasts), never
    /// below 0.
    public func remaining(at date: Date) -> TimeInterval {
        max(0, min(expiresAt.timeIntervalSince(date), TimeInterval(minutes) * 60))
    }

    /// How a group of `size` people stands against this offer.
    public func groupFit(groupSize size: Int) -> GroupFit {
        guard let minimum = groupMinimum else { return .anyone }
        return size >= minimum ? .fits(minimum: minimum) : .needsMore(minimum - size)
    }

    // MARK: Reading

    /// The offer an announcement carries, or `nil` when it carries none: the announcement is
    /// not of kind information, its first line is not a valid `@o1` line, or the human text
    /// after it is empty. Such an announcement is an ordinary one and is shown whole.
    public static func parse(_ announcement: Announcement) -> Offer? {
        guard announcement.kind == .information else { return nil }
        let text = announcement.text
        let firstLine: Substring
        let rest: Substring
        if let newline = text.firstIndex(of: "\n") {
            firstLine = text[..<newline]
            rest = text[text.index(after: newline)...]
        } else {
            firstLine = text[...]
            rest = ""
        }
        guard let line = parse(line: firstLine) else { return nil }
        let human = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !human.isEmpty else { return nil }
        let lineEnd = announcement.issuedAt.addingTimeInterval(TimeInterval(line.minutes) * 60)
        return Offer(
            id: announcement.id, place: line.place, text: human, minutes: line.minutes,
            groupMinimum: line.groupMinimum, issuedAt: announcement.issuedAt,
            expiresAt: min(lineEnd, announcement.expiresAt)
        )
    }

    /// The fields of a valid machine line.
    public struct Line: Sendable, Equatable {
        public let place: Place
        public let minutes: Int
        public let groupMinimum: Int?

        public init(place: Place, minutes: Int, groupMinimum: Int?) {
            self.place = place
            self.minutes = minutes
            self.groupMinimum = groupMinimum
        }
    }

    /// One machine line (without its newline), or `nil` when it is not a valid one: another
    /// marker or version, not exactly four fields, a field outside its grammar, or longer than
    /// 64 bytes. Digits and the fixed words are ASCII only; the free-text place may be any UTF-8.
    public static func parse<S: StringProtocol>(line: S) -> Line? {
        guard line.utf8.count <= maximumLineBytes else { return nil }
        let fields = String(line).split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == marker,
              let place = parsePlace(fields[1]),
              let minutes = parseNumber(fields[2], in: minutesRange) else { return nil }
        let groupMinimum: Int?
        if fields[3] == "-" {
            groupMinimum = nil
        } else {
            guard fields[3].hasPrefix("g"),
                  let minimum = parseNumber(fields[3].dropFirst(), in: groupMinimumRange) else { return nil }
            groupMinimum = minimum
        }
        return Line(place: place, minutes: minutes, groupMinimum: groupMinimum)
    }

    private static func parsePlace(_ field: Substring) -> Place? {
        if field == "-" { return .unspecified }
        if field.hasPrefix("p:") {
            let id = field.dropFirst(2)
            guard isVenuePlaceID(id) else { return nil }
            return .venue(id: String(id))
        }
        if field.hasPrefix("t:") {
            let label = String(field.dropFirst(2))
            return isValidLabel(label) ? .label(label) : nil
        }
        return nil
    }

    /// 16 lowercase hex characters.
    private static func isVenuePlaceID<S: StringProtocol>(_ id: S) -> Bool {
        id.utf8.count == 16 && id.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    /// A free-text place: 1 to 24 bytes, no `;`, no control character, no space at either end.
    static func isValidLabel(_ label: String) -> Bool {
        guard (1...maximumLabelBytes).contains(label.utf8.count),
              label == label.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return label.unicodeScalars.allSatisfy { $0 != ";" && $0.value >= 0x20 && $0.value != 0x7F && !(0x80...0x9F).contains($0.value) }
    }

    /// A decimal number written with ASCII digits only, no sign and no leading zero.
    private static func parseNumber<S: StringProtocol>(_ field: S, in range: ClosedRange<Int>) -> Int? {
        let bytes = Array(field.utf8)
        guard (1...3).contains(bytes.count), bytes.allSatisfy({ (0x30...0x39).contains($0) }),
              bytes[0] != 0x30 else { return nil }
        let value = bytes.reduce(0) { $0 * 10 + Int($1 - 0x30) }
        return range.contains(value) ? value : nil
    }

    /// The offers in `announcements` that are valid at `date`, newest first (the later
    /// `issuedAt`; at the same second the larger id).
    public static func valid(in announcements: [Announcement], at date: Date) -> [Offer] {
        announcements
            .compactMap { parse($0) }
            .filter { $0.isValid(at: date) }
            .sorted { ($0.issuedAt, $0.id) > ($1.issuedAt, $1.id) }
    }

    // MARK: Writing

    /// The machine line for `line`, or `nil` when the parser would not read it back as the
    /// same line (a label that breaks the grammar, minutes or group size out of range, a venue
    /// id that is not 16 lowercase hex characters).
    public static func machineLine(_ line: Line) -> String? {
        let place: String
        switch line.place {
        case .unspecified: place = "-"
        case let .venue(id):
            guard isVenuePlaceID(id) else { return nil }
            place = "p:" + id
        case let .label(label):
            guard isValidLabel(label) else { return nil }
            place = "t:" + label
        }
        guard minutesRange.contains(line.minutes) else { return nil }
        let group: String
        if let minimum = line.groupMinimum {
            guard groupMinimumRange.contains(minimum) else { return nil }
            group = "g\(minimum)"
        } else {
            group = "-"
        }
        let text = [marker, place, String(line.minutes), group].joined(separator: ";")
        return text.utf8.count <= maximumLineBytes ? text : nil
    }

    /// The whole announcement text: the machine line, `\n`, the human text trimmed. `nil` when
    /// the line is not writable or the human text is empty.
    public static func announcementText(_ line: Line, humanText: String) -> String? {
        let human = humanText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !human.isEmpty, let machine = machineLine(line) else { return nil }
        return machine + "\n" + human
    }
}

/// At most `limit` uses in any sliding window of `window` seconds. A plain value with no clock
/// of its own: the caller passes the time and keeps `times` (for example in `UserDefaults`).
/// Used for the organizer's offers (4 an hour) and for an attendee's offer notifications
/// (3 an hour).
public struct HourlyCap: Sendable, Equatable {
    public let limit: Int
    public let window: TimeInterval
    /// The moments of the uses still inside the window, oldest first.
    public private(set) var times: [Date]

    public init(limit: Int, window: TimeInterval = 3600, times: [Date] = []) {
        self.limit = limit
        self.window = window
        self.times = times.sorted()
    }

    /// How many uses are left at `now`.
    public func remaining(at now: Date) -> Int {
        max(0, limit - recent(at: now).count)
    }

    /// When the next use is allowed: `now` if one is left, otherwise the moment the oldest
    /// use in the window falls out of it.
    public func nextAvailable(after now: Date) -> Date {
        let recent = recent(at: now)
        guard recent.count >= limit, limit > 0, let blocking = recent.dropLast(limit - 1).last else { return now }
        return blocking.addingTimeInterval(window)
    }

    /// Records a use at `now` and returns true when one was left; false and no record otherwise.
    @discardableResult
    public mutating func use(at now: Date) -> Bool {
        times = recent(at: now)
        guard times.count < limit else { return false }
        times.append(now)
        return true
    }

    /// The uses in the window that ends at `now`. A use dated after `now` (a clock that moved
    /// back) still counts, so the cap cannot be cleared by setting the clock back.
    private func recent(at now: Date) -> [Date] {
        times.filter { now.timeIntervalSince($0) < window }.sorted()
    }
}
