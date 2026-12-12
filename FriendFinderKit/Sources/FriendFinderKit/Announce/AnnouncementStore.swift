import Foundation

/// Why `AnnouncementStore.accept` turned a part away.
enum AnnouncementRejection: Sendable, Equatable {
    /// Past `issuedAt + validMinutes`.
    case expired
    /// `issuedAt` more than 120 s after now.
    case issuedInFuture
    /// Its header differs from the parts already held for that ID, or it differs from the
    /// part already held at its index.
    case inconsistent
    /// The joined text of the complete announcement is not valid UTF-8 (this part, and any
    /// later part of that ID, is refused).
    case invalidText
    /// The store is full of newer announcements.
    case evicted
}

/// Verified announcement parts, assembled into announcements. Owned by the engine and
/// used only on its queue; a value type with no clock of its own (every call takes `now`).
///
/// Bounded: at most `capacity` announcement IDs, in progress or complete; the oldest
/// `issuedAt` is evicted first. Every part that reaches it already carries a valid organizer
/// signature, so nobody else can fill it.
struct AnnouncementStore: Sendable {
    enum AcceptResult: Sendable, Equatable {
        /// Already held, or the same content signed again; nothing changed.
        case duplicate
        /// Kept; the announcement still lacks parts.
        case stored
        /// This part completed the announcement. Reported once per announcement.
        case completed(Announcement)
        case rejected(AnnouncementRejection)
    }

    static let defaultCapacity = 32

    private struct Entry: Sendable {
        /// The first accepted part, whose header every later part must share.
        let header: AnnouncementPart
        var parts: [Int: AnnouncementPart] = [:]
        var announcement: Announcement?
        var isInvalid = false

        var issuedAt: Date { header.issuedAt }
        var expiresAt: Date { header.expiresAt }
    }

    let capacity: Int
    private var entries: [UInt64: Entry] = [:]

    init(capacity: Int = AnnouncementStore.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    /// Number of announcement IDs held, in progress or complete.
    var count: Int { entries.count }

    /// Takes one verified part (from `AnnouncementCodec.decodePart`).
    mutating func accept(_ part: AnnouncementPart, now: Date) -> AcceptResult {
        guard now < part.expiresAt else { return .rejected(.expired) }
        guard part.issuedAt.timeIntervalSince(now) <= Announcement.clockSkewTolerance else {
            return .rejected(.issuedInFuture)
        }

        if var entry = entries[part.id] {
            guard entry.header.sharesHeader(with: part) else { return .rejected(.inconsistent) }
            guard !entry.isInvalid else { return .rejected(.invalidText) }
            if let held = entry.parts[part.partIndex] {
                // CryptoKit may randomize signatures: the same content signed twice is a duplicate.
                return held.signedBody == part.signedBody ? .duplicate : .rejected(.inconsistent)
            }
            entry.parts[part.partIndex] = part
            let result = Self.complete(&entry)
            entries[part.id] = entry
            return result
        }

        prune(now: now)
        if entries.count >= capacity {
            guard let oldest = oldestHeader(), Self.isOlder(oldest, than: part) else {
                return .rejected(.evicted)
            }
            entries[oldest.id] = nil
        }
        var entry = Entry(header: part)
        entry.parts[part.partIndex] = part
        let result = Self.complete(&entry)
        entries[part.id] = entry
        return result
    }

    /// Complete, valid announcements at `date`, newest `issuedAt` first.
    func active(at date: Date) -> [Announcement] {
        activeEntries(at: date).compactMap(\.announcement)
    }

    /// The signed parts, in index order, of every complete announcement valid at `date`,
    /// newest first: exactly the bytes that came in, for re-broadcast and upload.
    func rawParts(at date: Date) -> [[Data]] {
        signedParts(at: date).map { $0.map(\.rawValue) }
    }

    /// `rawParts(at:)` with each part decoded (its expiry included).
    func signedParts(at date: Date) -> [[AnnouncementPart]] {
        activeEntries(at: date).map { entry in
            entry.parts.sorted { $0.key < $1.key }.map(\.value)
        }
    }

    /// Drops every announcement, complete or not, that has expired at `now`.
    mutating func prune(now: Date) {
        entries = entries.filter { now < $0.value.expiresAt }
    }

    // MARK: - Private

    private static func complete(_ entry: inout Entry) -> AcceptResult {
        guard entry.parts.count == entry.header.partCount else { return .stored }
        var bytes = Data()
        for index in 0..<entry.header.partCount {
            guard let part = entry.parts[index] else { return .stored }
            bytes.append(part.textSlice)
        }
        guard let text = strictUTF8(bytes) else {
            entry.isInvalid = true
            return .rejected(.invalidText)
        }
        let announcement = Announcement(
            id: entry.header.id,
            kind: entry.header.kind,
            text: text,
            issuedAt: entry.issuedAt,
            expiresAt: entry.expiresAt
        )
        entry.announcement = announcement
        return .completed(announcement)
    }

    private func activeEntries(at date: Date) -> [Entry] {
        entries.values
            .filter { entry in
                guard let announcement = entry.announcement else { return false }
                return announcement.isValid(at: date)
            }
            .sorted { Self.isOlder($1.header, than: $0.header) }
    }

    private func oldestHeader() -> AnnouncementPart? {
        entries.values.min { Self.isOlder($0.header, than: $1.header) }?.header
    }

    /// Older `issuedAt` first; equal times ordered by ID so the order is total.
    private static func isOlder(_ lhs: AnnouncementPart, than rhs: AnnouncementPart) -> Bool {
        if lhs.issuedAtSeconds != rhs.issuedAtSeconds {
            return lhs.issuedAtSeconds < rhs.issuedAtSeconds
        }
        return lhs.id < rhs.id
    }

    /// The string if `bytes` is valid UTF-8, otherwise `nil` (no repair).
    private static func strictUTF8(_ bytes: Data) -> String? {
        let decoded = String(decoding: bytes, as: UTF8.self)
        return Data(decoded.utf8) == bytes ? decoded : nil
    }
}
