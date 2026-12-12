import Foundation

/// Timing and limits of `MeetingPointBoard`.
struct MeetingPointConfig: Sendable, Equatable {
    /// A point expires this long after its `setAt`, whoever holds it.
    var lifetime: TimeInterval = 6 * 60 * 60
    /// A record whose `setAt` is more than this far ahead of this phone's clock is refused.
    /// The same 120 s as the group acceptance rule for `sentAt` (WIRE_FORMAT section 6, rule 5).
    var maxFutureSkew: TimeInterval = TimeInterval(FriendTable.maxFutureSkewMillis) / 1000
    /// The current record is sent again this long after this phone last sent or received it...
    var reannounceInterval: TimeInterval = 60
    /// ...give or take this fraction, drawn again every time, so that phones do not keep step.
    var reannounceJitter = 0.2
    /// After `memberAppeared`, the record is sent again after a delay drawn from this range...
    var appearedDelay: ClosedRange<TimeInterval> = 1...3
    /// ...and `memberAppeared` schedules at most one such send per this long.
    var appearedMinSpacing: TimeInterval = 10
    /// The copies the engine sends for a local `set` or `clear`.
    var burst = MeetingPointBoard.Burst.standard

    static let standard = MeetingPointConfig()
}

/// The meeting point of one group, as one phone knows it: the pure state machine behind
/// `MeetingPoint`.
///
/// Not thread-safe and without a queue, clock or timer of its own: the engine owns it on its
/// queue and passes the time to every method. Methods return the packets to send; the engine
/// seals each one into a group frame (type 0x14) and sends it over Bluetooth and the internet.
/// The engine calls `tick(now:)` about once a second and `memberAppeared(now:)` when a new
/// member or a new link shows up. It never logs a coordinate, a label or a member ID.
///
/// Ordering is "last writer wins". A record replaces the held one when its `setAt` is greater,
/// or equal and its `setBy` is greater (bytes compared from the first, which is numeric order
/// for the big-endian ID). Clearing is a record too: a tombstone that is held, and sent again,
/// until it expires, so an older copy of the point that arrives late cannot come back. A
/// tombstone outlives every copy it covers, because those have an older `setAt`.
///
/// Trust: every member of a group holds the same symmetric key, so every member is trusted
/// as much as any other. Any member may therefore send a record that someone else set (that is
/// how a late joiner, or a phone that was out of range, gets it), and `handle` does not
/// require the authenticated frame sender to be `setBy`. A member who wants to disrupt the
/// group can already do that by sending positions in another member's name (DECISIONS,
/// known limits); the board only guarantees that all honest phones converge.
final class MeetingPointBoard {
    // MARK: - Types

    /// What is held: the newest record seen, a point or a tombstone. Coordinates are kept as
    /// on the wire, so that a point looks the same on the phone that set it and on every other.
    struct Record: Equatable, Sendable {
        var setBy: FriendID
        var setAtMillis: UInt64
        var isCleared: Bool
        var latitudeE7: Int32
        var longitudeE7: Int32
        var label: String

        /// `true` when this record is ordered after `other` (last writer wins).
        func isNewer(than other: Record) -> Bool {
            if setAtMillis != other.setAtMillis { return setAtMillis > other.setAtMillis }
            return setBy.rawValue > other.setBy.rawValue
        }

        func sameKey(as other: Record) -> Bool {
            setBy == other.setBy && setAtMillis == other.setAtMillis
        }
    }

    enum Rejection: Equatable, Sendable {
        /// `setAt` is more than `maxFutureSkew` ahead of now.
        case fromTheFuture
        /// `setAt` is more than `lifetime` ago.
        case expired
        /// A point with a coordinate that is not finite or is out of range.
        case invalidCoordinate
    }

    enum Outcome: Equatable, Sendable {
        /// The record is now the held one. `changed` is `true` when what `current(now:)` shows
        /// is different (a point appeared, moved, was replaced or was cleared) and `false`
        /// when only the held record changed (a tombstone replaced a tombstone, or arrived
        /// when no point was held).
        case accepted(changed: Bool)
        /// The held record, again.
        case duplicate
        /// Older than the held record in the ordering above: not kept.
        case stale
        case rejected(Rejection)
    }

    /// How many copies of a freshly set record the engine sends, and how far apart. The engine
    /// sends the first at once, then copy `n` after `n × spacing` (`copyDelays`), each as a
    /// fresh frame around a newly sealed copy of the same packet, the way it sends a ping.
    /// Receivers see the copies as duplicates.
    struct Burst: Equatable, Sendable {
        static let standard = Burst(count: 3, spacing: 1.5)

        var count: Int
        var spacing: TimeInterval

        /// The delays after the first send, one per extra copy.
        var copyDelays: [TimeInterval] {
            count > 1 ? (1..<count).map { TimeInterval($0) * spacing } : []
        }
    }

    /// What a local action asks the engine to send.
    struct Outgoing: Equatable, Sendable {
        /// Empty when the action changed nothing (`clear` with no point held, or an invalid
        /// coordinate in `set`); otherwise one packet.
        var packets: [MeetingPointPacket]
        /// Send each of `packets` this way; `nil` when there are none.
        var burst: Burst?

        static let none = Outgoing(packets: [], burst: nil)
    }

    /// Numbers only, for diagnostics.
    struct Counters: Equatable, Sendable {
        /// Records that became the held one.
        var accepted = 0
        var duplicates = 0
        var stale = 0
        var rejected = 0
        /// Packets handed to the engine (by `set`, `clear`, `tick`), not counting burst copies.
        var sent = 0
    }

    /// Wraps the injected generator so it can be stored and used with `inout`.
    private struct AnyGenerator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    // MARK: - State

    let me: FriendID
    let config: MeetingPointConfig
    private(set) var counters = Counters()
    private var random: AnyGenerator
    private var record: Record?
    /// When the held record is next sent again; `nil` until the first `tick` after a restore.
    private var nextAnnounceAt: Date?
    /// A send requested by `memberAppeared`.
    private var soonAt: Date?
    private var lastAppearedAt: Date?

    init(
        me: FriendID,
        config: MeetingPointConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.me = me
        self.config = config
        self.random = AnyGenerator(base: random)
    }

    /// Restores a board from `persisted`. Data that cannot be read gives an empty board.
    convenience init(
        me: FriendID,
        restoring data: Data?,
        config: MeetingPointConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.init(me: me, config: config, random: random)
        if let data, let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
           snapshot.version == Snapshot.currentVersion, let restored = snapshot.record.validRecord {
            record = restored
        }
    }

    // MARK: - Reading

    /// The meeting point as the app shows it, or `nil` when there is none (nothing set, cleared,
    /// or expired at `now`).
    func current(now: Date) -> MeetingPoint? {
        let nowMillis = Self.millis(now)
        guard let record, !record.isCleared, !isUnusable(record, nowMillis: nowMillis) else { return nil }
        return MeetingPoint(
            coordinate: Coordinate(
                latitude: MeetingPointPacket.degrees(e7: record.latitudeE7),
                longitude: MeetingPointPacket.degrees(e7: record.longitudeE7)
            ),
            label: record.label.isEmpty ? nil : record.label,
            setBy: record.setBy,
            isMine: record.setBy == me,
            setAt: Self.date(millis: record.setAtMillis),
            expiresAt: Self.date(millis: expiresAtMillis(record))
        )
    }

    // MARK: - Local actions

    /// Sets the point. Its `setAt` is `now`, or one millisecond after the held record's when
    /// that is later, so that a local action always wins over what this phone has seen, even
    /// when its clock is slow. An invalid coordinate changes nothing and returns `.none`.
    func set(coordinate: Coordinate, label: String?, now: Date) -> Outgoing {
        let nowMillis = Self.millis(now)
        dropExpired(nowMillis: nowMillis)
        guard let latitude = MeetingPointPacket.e7(coordinate.latitude, limit: 90),
              let longitude = MeetingPointPacket.e7(coordinate.longitude, limit: 180) else {
            counters.rejected += 1
            return .none
        }
        let new = Record(
            setBy: me,
            setAtMillis: localSetAtMillis(nowMillis: nowMillis),
            isCleared: false,
            latitudeE7: latitude,
            longitudeE7: longitude,
            label: MeetingPointPacket.normalisedLabel(label ?? "")
        )
        return adopt(new, now: now)
    }

    /// Clears the point with a tombstone. Returns `.none` when there is no point to clear.
    func clear(now: Date) -> Outgoing {
        let nowMillis = Self.millis(now)
        dropExpired(nowMillis: nowMillis)
        guard let held = record, !held.isCleared else { return .none }
        let tombstone = Record(
            setBy: me,
            setAtMillis: localSetAtMillis(nowMillis: nowMillis),
            isCleared: true,
            latitudeE7: 0,
            longitudeE7: 0,
            label: ""
        )
        return adopt(tombstone, now: now)
    }

    // MARK: - Incoming

    /// Takes a decoded packet. `sender` is the authenticated sender of the frame; it is not
    /// compared with `setBy`, on purpose (see the trust statement on the class).
    ///
    /// `hearingCountsAsSending` says whether hearing the held record, a new one or the same
    /// again, moves this phone's next send a full interval away and cancels a send asked for by
    /// `memberAppeared` (the default). The engine passes `false` for a packet that did not come
    /// over Bluetooth: a copy fetched from the internet says nothing about the neighbours in
    /// Bluetooth range, who may have heard no copy at all.
    func handle(
        _ packet: MeetingPointPacket,
        sender: FriendID,
        now: Date,
        hearingCountsAsSending: Bool = true
    ) -> Outcome {
        let nowMillis = Self.millis(now)
        dropExpired(nowMillis: nowMillis)

        guard packet.setAtMillis <= latestAllowedSetAtMillis(nowMillis: nowMillis) else {
            return reject(.fromTheFuture)
        }
        guard nowMillis < expiresAtMillis(packet.setAtMillis) else { return reject(.expired) }

        var latitude: Int32 = 0
        var longitude: Int32 = 0
        if !packet.isCleared {
            guard let lat = MeetingPointPacket.e7(packet.coordinate.latitude, limit: 90),
                  let lon = MeetingPointPacket.e7(packet.coordinate.longitude, limit: 180) else {
                return reject(.invalidCoordinate)
            }
            latitude = lat
            longitude = lon
        }
        let incoming = Record(
            setBy: packet.setBy,
            setAtMillis: packet.setAtMillis,
            isCleared: packet.isCleared,
            latitudeE7: latitude,
            longitudeE7: longitude,
            label: packet.isCleared ? "" : MeetingPointPacket.normalisedLabel(packet.label)
        )

        let before = record
        if let held = before {
            if incoming.sameKey(as: held) {
                counters.duplicates += 1
                if hearingCountsAsSending { heardHeldRecord(now: now) }
                return .duplicate
            }
            guard incoming.isNewer(than: held) else {
                counters.stale += 1
                return .stale
            }
        }
        record = incoming
        counters.accepted += 1
        if hearingCountsAsSending { heardHeldRecord(now: now) }
        let wasShown = before.map { !$0.isCleared } ?? false
        let changed = incoming.isCleared ? wasShown : true
        return .accepted(changed: changed)
    }

    // MARK: - Time

    /// Drops an expired record and returns the packet to send again when it is due: the held
    /// record, `reannounceInterval` (give or take the jitter) after this phone last sent or
    /// received it, or when `memberAppeared` asked for a send. At most one packet.
    func tick(now: Date) -> [MeetingPointPacket] {
        dropExpired(nowMillis: Self.millis(now))
        guard let held = record else { return [] }
        guard let nextAnnounceAt else {
            // Restored from storage: the first round counts from now.
            self.nextAnnounceAt = now.addingTimeInterval(jitteredInterval())
            return []
        }
        let soonIsDue = soonAt.map { $0 <= now } ?? false
        guard soonIsDue || nextAnnounceAt <= now else { return [] }
        return [sendAgain(held, now: now)]
    }

    /// A new member or a new link showed up: sends the held record again after 1 to 3 s,
    /// unless there is none, one is already scheduled, or one was scheduled less than
    /// `appearedMinSpacing` ago. Returns whether a send was scheduled.
    @discardableResult
    func memberAppeared(now: Date) -> Bool {
        dropExpired(nowMillis: Self.millis(now))
        guard record != nil, soonAt == nil else { return false }
        if let last = lastAppearedAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < config.appearedMinSpacing { return false }
        }
        lastAppearedAt = now
        soonAt = now.addingTimeInterval(Double.random(in: config.appearedDelay, using: &random))
        return true
    }

    /// Forgets everything: the record, the schedule and the counters. For leaving the group.
    func reset() {
        record = nil
        nextAnnounceAt = nil
        soonAt = nil
        lastAppearedAt = nil
        counters = Counters()
    }

    // MARK: - Persistence

    /// The held record (a point or a tombstone) as bytes the engine can keep with the group
    /// state, or `nil` when none is held. Contains the coordinate: store it like the group key
    /// state, never log it.
    var persisted: Data? {
        guard let record else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(Snapshot(version: Snapshot.currentVersion, record: Snapshot.Stored(record)))
    }

    private struct Snapshot: Codable {
        static let currentVersion = 1

        struct Stored: Codable {
            var setBy: UInt64
            var setAtMillis: UInt64
            var isCleared: Bool
            var latitudeE7: Int32
            var longitudeE7: Int32
            var label: String

            init(_ record: Record) {
                setBy = record.setBy.rawValue
                setAtMillis = record.setAtMillis
                isCleared = record.isCleared
                latitudeE7 = record.latitudeE7
                longitudeE7 = record.longitudeE7
                label = record.label
            }

            /// `nil` when the stored values break a rule of the wire format.
            var validRecord: Record? {
                // Range checks, not `abs`: `abs(Int32.min)` does not trap here, it stays negative.
                let latitudes = Int32(-90 * 10_000_000)...Int32(90 * 10_000_000)
                let longitudes = Int32(-180 * 10_000_000)...Int32(180 * 10_000_000)
                guard latitudes.contains(latitudeE7), longitudes.contains(longitudeE7) else { return nil }
                // A date that `Date` and `MeetingPoint.id` can carry; a real one is far below it.
                guard setAtMillis <= UInt64(Int64.max) else { return nil }
                if isCleared, latitudeE7 != 0 || longitudeE7 != 0 || !label.isEmpty { return nil }
                guard MeetingPointPacket.normalisedLabel(label) == label else { return nil }
                return Record(
                    setBy: FriendID(rawValue: setBy), setAtMillis: setAtMillis, isCleared: isCleared,
                    latitudeE7: latitudeE7, longitudeE7: longitudeE7, label: label
                )
            }
        }

        var version: Int
        var record: Stored
    }

    // MARK: - Private

    /// Makes a local record the held one and builds the packet to send.
    private func adopt(_ new: Record, now: Date) -> Outgoing {
        record = new
        soonAt = nil
        counters.accepted += 1
        return Outgoing(packets: [sendAgain(new, now: now)], burst: config.burst)
    }

    /// Counts a send and moves the next round a full interval away.
    private func sendAgain(_ held: Record, now: Date) -> MeetingPointPacket {
        soonAt = nil
        nextAnnounceAt = now.addingTimeInterval(jitteredInterval())
        counters.sent += 1
        return Self.packet(for: held)
    }

    /// Hearing the held record, from anyone, counts as sending it: the next round is a full
    /// interval away, so a group in range does not send one copy per phone a minute. It also
    /// cancels a send that `memberAppeared` asked for and that has not happened yet: the phone
    /// that sent covered the newcomer, so a crowd that hears each other sends one copy for a
    /// new link, not one per phone.
    private func heardHeldRecord(now: Date) {
        nextAnnounceAt = now.addingTimeInterval(jitteredInterval())
        soonAt = nil
    }

    private func reject(_ reason: Rejection) -> Outcome {
        counters.rejected += 1
        return .rejected(reason)
    }

    private func jitteredInterval() -> TimeInterval {
        let jitter = min(max(config.reannounceJitter, 0), 1)
        let factor = jitter == 0 ? 1 : Double.random(in: (1 - jitter)...(1 + jitter), using: &random)
        return config.reannounceInterval * factor
    }

    private func localSetAtMillis(nowMillis: UInt64) -> UInt64 {
        guard let held = record else { return nowMillis }
        return max(nowMillis, min(held.setAtMillis, UInt64.max - 1) + 1)
    }

    /// Drops the held record when it has expired, or when it is more than `maxFutureSkew` ahead
    /// of the clock (restored from storage, or the clock was set back): `handle` would refuse
    /// such a record, and it would otherwise make every real newer point `.stale`.
    private func dropExpired(nowMillis: UInt64) {
        guard let held = record, isUnusable(held, nowMillis: nowMillis) else { return }
        record = nil
        nextAnnounceAt = nil
        soonAt = nil
    }

    private func isUnusable(_ record: Record, nowMillis: UInt64) -> Bool {
        nowMillis >= expiresAtMillis(record) || record.setAtMillis > latestAllowedSetAtMillis(nowMillis: nowMillis)
    }

    private func latestAllowedSetAtMillis(nowMillis: UInt64) -> UInt64 {
        let skewMillis = UInt64(max(0, config.maxFutureSkew) * 1000)
        let (sum, overflow) = nowMillis.addingReportingOverflow(skewMillis)
        return overflow ? UInt64.max : sum
    }

    private func expiresAtMillis(_ record: Record) -> UInt64 {
        expiresAtMillis(record.setAtMillis)
    }

    private func expiresAtMillis(_ setAtMillis: UInt64) -> UInt64 {
        let (sum, overflow) = setAtMillis.addingReportingOverflow(UInt64(max(0, config.lifetime) * 1000))
        return overflow ? UInt64.max : sum
    }

    private static func packet(for record: Record) -> MeetingPointPacket {
        if record.isCleared {
            return .cleared(setBy: record.setBy, setAtMillis: record.setAtMillis)
        }
        return MeetingPointPacket(
            setBy: record.setBy,
            setAtMillis: record.setAtMillis,
            coordinate: Coordinate(
                latitude: MeetingPointPacket.degrees(e7: record.latitudeE7),
                longitude: MeetingPointPacket.degrees(e7: record.longitudeE7)
            ),
            label: record.label
        )
    }

    /// Whole milliseconds since the Unix epoch, 0 for a date before it.
    static func millis(_ date: Date) -> UInt64 {
        let value = (date.timeIntervalSince1970 * 1000).rounded(.down)
        guard value.isFinite, value > 0 else { return 0 }
        return value >= Double(UInt64.max) ? UInt64.max : UInt64(value)
    }

    static func date(millis: UInt64) -> Date {
        Date(timeIntervalSince1970: Double(millis) / 1000)
    }
}
