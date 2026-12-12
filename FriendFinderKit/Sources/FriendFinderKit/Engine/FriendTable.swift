import Foundation

/// What this phone knows about the other members of its group. Pure value type;
/// the engine owns one and touches it only on its queue.
struct FriendTable: Equatable, Sendable {
    /// Why a decrypted packet was not applied.
    enum Rejection: Error, Equatable, Sendable {
        /// WIRE_FORMAT §6 rule 5: `sentAt` more than 120 s ahead of this phone's clock.
        case fromTheFuture
        /// WIRE_FORMAT §6 rule 6: `sentAt` not newer than the last accepted one for the member and type.
        case replayed
        /// The packet carries this phone's own member ID.
        case ownPacket
    }

    /// WIRE_FORMAT §6 rule 5.
    static let maxFutureSkewMillis: UInt64 = 120_000
    /// A member not heard from for this long is removed (`removeSilentMembers`).
    static let silenceLimitMillis: UInt64 = 60 * 60 * 1000
    /// At most this many members are kept; a new one evicts the least recently heard.
    static let capacity = 64

    struct Entry: Equatable, Sendable {
        var name: String = ""
        var position: PositionPacket.State?
        var battery: UInt8?
        /// The transport of the newest accepted packet (see `accept` for copies).
        var source: Source = .bluetooth
        /// Last accepted `sentAt` per frame type. In memory only.
        var lastSentAtMillis: [MeshFrameType: UInt64] = [:]
        /// Type and `sentAt` of the newest accepted packet: the one `source` belongs to.
        var newest: Stamp?
        /// Whether any packet was accepted from this member since launch.
        var heardFrom = false
        /// When a packet from this member was last accepted (this phone's clock), or when
        /// the entry was restored at launch. In memory only.
        var lastHeardMillis: UInt64 = 0
    }

    /// Identifies one packet of a member: its type and `sentAt`.
    struct Stamp: Equatable, Sendable {
        var type: MeshFrameType
        var sentAtMillis: UInt64
    }

    private(set) var entries: [FriendID: Entry] = [:]

    init() {}

    /// Members whose names survived a relaunch. They appear without a position and count
    /// as heard at `nowMillis` (launch time); at most `capacity` are kept, lowest IDs first.
    init(restoring known: [PersistedState.KnownFriend], nowMillis: UInt64) {
        for friend in known.sorted(by: { $0.memberID < $1.memberID }).prefix(Self.capacity) {
            entries[FriendID(rawValue: friend.memberID)] = Entry(name: friend.name, lastHeardMillis: nowMillis)
        }
    }

    /// Outcome of `accept`.
    struct Accepted: Equatable, Sendable {
        /// First packet from this member since launch.
        var isFirstFromMember: Bool
        /// The member's name changed (profile packets only).
        var nameChanged: Bool
        /// The packet was a copy of the newest one, arriving over a better transport: only
        /// the member's `source` changed, nothing was applied again.
        var onlySourceUpgraded = false
    }

    /// Applies WIRE_FORMAT §6 rules 5 and 6 and, when they pass, the packet.
    ///
    /// The same frame can arrive twice, over Bluetooth and over the internet, with the same
    /// `sentAt`; rule 6 rejects the second copy. When that copy has the same type and
    /// `sentAt` as the member's newest accepted packet and arrives over a better transport
    /// (Bluetooth, then bridge, then internet), it upgrades the member's `source` without
    /// applying the packet again (`Accepted.onlySourceUpgraded`).
    /// - Parameters:
    ///   - myID: This phone's member ID; packets carrying it are rejected.
    mutating func accept(
        _ packet: GroupPacket,
        sentAtMillis: UInt64,
        source: Source,
        myID: FriendID,
        nowMillis: UInt64
    ) -> Result<Accepted, Rejection> {
        let memberID = packet.memberID
        guard memberID != myID else { return .failure(.ownPacket) }
        guard sentAtMillis <= nowMillis &+ Self.maxFutureSkewMillis else { return .failure(.fromTheFuture) }

        var entry = entries[memberID] ?? Entry()
        let type = packet.frameType
        if let last = entry.lastSentAtMillis[type], sentAtMillis <= last {
            if entry.newest == Stamp(type: type, sentAtMillis: sentAtMillis),
               Self.rank(of: source) > Self.rank(of: entry.source) {
                entry.source = source
                entry.lastHeardMillis = max(entry.lastHeardMillis, nowMillis)
                entries[memberID] = entry
                return .success(Accepted(isFirstFromMember: false, nameChanged: false, onlySourceUpgraded: true))
            }
            return .failure(.replayed)
        }
        entry.lastSentAtMillis[type] = sentAtMillis

        let isFirst = !entry.heardFrom
        entry.heardFrom = true
        entry.source = source
        entry.newest = Stamp(type: type, sentAtMillis: sentAtMillis)
        entry.lastHeardMillis = nowMillis
        var nameChanged = false

        switch packet {
        case .position(let position):
            // "No fix" keeps the last coordinate with its own fix time, so it ages into
            // recent and old by itself; "paused" hides it.
            switch (position.state, entry.position) {
            case (.noFix, .fix?):
                break
            default:
                entry.position = position.state
            }
            entry.battery = position.battery
        case .profile(let profile):
            nameChanged = entry.name != profile.name
            entry.name = profile.name
        case .ping:
            // The engine turns a ping into an event; the table keeps only the replay
            // state, the source and the time heard.
            break
        case .seek:
            // The engine turns a seek packet into events; the table keeps only the replay
            // state, the source and the time heard, as for a ping.
            break
        case .meetingPoint, .precision:
            // The engine never offers these: the frame's sender is not `setBy`, so the
            // replay rule of this table would apply to the wrong member (WIRE_FORMAT §13).
            break
        }
        entries[memberID] = entry
        evictBeyondCapacity(keeping: memberID)
        return .success(Accepted(isFirstFromMember: isFirst, nameChanged: nameChanged))
    }

    /// Bluetooth is better than a bridge, a bridge better than the internet.
    static func rank(of source: Source) -> Int {
        switch source {
        case .bluetooth: return 2
        case .bridge: return 1
        case .internet: return 0
        }
    }

    /// Removes the members not heard from for more than `silenceLimitMillis` before
    /// `nowMillis`. Returns how many were removed.
    @discardableResult
    mutating func removeSilentMembers(nowMillis: UInt64) -> Int {
        let silent = entries.filter { _, entry in
            nowMillis > entry.lastHeardMillis && nowMillis - entry.lastHeardMillis > Self.silenceLimitMillis
        }
        for id in silent.keys {
            entries.removeValue(forKey: id)
        }
        return silent.count
    }

    /// Keeps at most `capacity` entries, evicting the least recently heard (lowest ID on a tie).
    private mutating func evictBeyondCapacity(keeping kept: FriendID) {
        while entries.count > Self.capacity {
            let oldest = entries
                .filter { $0.key != kept }
                .min { lhs, rhs in
                    (lhs.value.lastHeardMillis, lhs.key.rawValue) < (rhs.value.lastHeardMillis, rhs.key.rawValue)
                }
            guard let oldest else { return }
            entries.removeValue(forKey: oldest.key)
        }
    }

    /// Names worth keeping across launches.
    var knownFriends: [PersistedState.KnownFriend] {
        entries
            .filter { !$0.value.name.isEmpty }
            .map { PersistedState.KnownFriend(memberID: $0.key.rawValue, name: $0.value.name) }
            .sorted { $0.memberID < $1.memberID }
    }

    /// Public projection, sorted by name, then member ID.
    var states: [FriendState] {
        entries
            .map { Self.state(id: $0.key, entry: $0.value) }
            .sorted { lhs, rhs in
                let order = lhs.name.localizedStandardCompare(rhs.name)
                if order != .orderedSame { return order == .orderedAscending }
                return lhs.id.rawValue < rhs.id.rawValue
            }
    }

    private static func state(id: FriendID, entry: Entry) -> FriendState {
        var coordinate: Coordinate?
        var updatedAt: Date?
        var accuracy: Double?
        var isPaused = false
        switch entry.position {
        case .fix(let fix):
            coordinate = fix.coordinate
            updatedAt = fix.time
            accuracy = fix.accuracyMeters.map(Double.init)
        case .paused:
            isPaused = true
        case .noFix, nil:
            break
        }
        return FriendState(
            id: id,
            name: entry.name,
            coordinate: coordinate,
            updatedAt: updatedAt,
            source: entry.source,
            battery: entry.battery,
            accuracyMeters: accuracy,
            isPaused: isPaused
        )
    }
}
