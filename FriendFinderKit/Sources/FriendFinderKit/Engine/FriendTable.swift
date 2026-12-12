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

    struct Entry: Equatable, Sendable {
        var name: String = ""
        var position: PositionPacket.State?
        var battery: UInt8?
        var source: Source = .bluetooth
        /// Last accepted `sentAt` per frame type. In memory only.
        var lastSentAtMillis: [MeshFrameType: UInt64] = [:]
        /// Whether any packet was accepted from this member since launch.
        var heardFrom = false
    }

    private(set) var entries: [FriendID: Entry] = [:]

    init() {}

    /// Members whose names survived a relaunch. They appear without a position.
    init(restoring known: [PersistedState.KnownFriend]) {
        for friend in known {
            entries[FriendID(rawValue: friend.memberID)] = Entry(name: friend.name)
        }
    }

    /// Outcome of `accept`.
    struct Accepted: Equatable, Sendable {
        /// First packet from this member since launch.
        var isFirstFromMember: Bool
        /// The member's name changed (profile packets only).
        var nameChanged: Bool
    }

    /// Applies WIRE_FORMAT §6 rules 5 and 6 and, when they pass, the packet.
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
            return .failure(.replayed)
        }
        entry.lastSentAtMillis[type] = sentAtMillis

        let isFirst = !entry.heardFrom
        entry.heardFrom = true
        entry.source = source
        var nameChanged = false

        switch packet {
        case .position(let position):
            entry.position = position.state
            entry.battery = position.battery
        case .profile(let profile):
            nameChanged = entry.name != profile.name
            entry.name = profile.name
        case .ping:
            // Pings arrive in a later milestone; the replay state above is still kept.
            break
        }
        entries[memberID] = entry
        return .success(Accepted(isFirstFromMember: isFirst, nameChanged: nameChanged))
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
