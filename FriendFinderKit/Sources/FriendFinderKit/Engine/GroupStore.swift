import Foundation

/// Everything the engine keeps across launches, stored as one small blob.
///
/// Holds the group key and, in organizer mode, the organizer code: never log them, never
/// print them.
///
/// Decoding tolerates missing fields (each takes its default), so a blob written by an
/// older version still loads after an update that adds a field.
struct PersistedState: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        /// The 32-byte group key.
        var key: Data
        /// This phone's member ID in the group.
        var memberID: UInt64
        /// Name of the member whose invite this phone scanned; this phone's own name when it created the group.
        var inviterName: String
        /// The meeting point record this phone holds (`MeetingPointBoard.persisted`): a point
        /// or a tombstone. Contains a coordinate: never log it. Absent in state written before
        /// the meeting point existed, which decodes with none. Dropped with the group.
        var meetingPoint: Data?

        init(key: Data, memberID: UInt64, inviterName: String, meetingPoint: Data? = nil) {
            self.key = key
            self.memberID = memberID
            self.inviterName = inviterName
            self.meetingPoint = meetingPoint
        }
    }

    struct KnownFriend: Codable, Equatable, Sendable {
        var memberID: UInt64
        var name: String
    }

    /// An announcement this install already reported (`announcementReceived`) or sent itself.
    struct NotifiedAnnouncement: Codable, Equatable, Sendable {
        var id: UInt64
        /// After this the announcement is refused anyway, so the entry may be dropped.
        var expiresAt: Date
    }

    var displayName: String
    var group: Group?
    var knownFriends: [KnownFriend]
    var isSharing: Bool
    /// When `isSharing` flips to the opposite value; nil when no flip is scheduled.
    /// Stored under the key `sharingResumesAt`, its name when only a pause could end.
    var sharingFlipsAt: Date?
    /// True between `start()` and `stop()`, so a relaunch by iOS restarts the transports.
    var wasRunning: Bool
    /// The user's crowd density consent (`FriendFinder.setCrowdSharing`). Off when missing,
    /// so a blob written before the crowd feature decodes with sharing off.
    var crowdSharing: Bool
    /// The organizer code given to `FriendFinder.unlockOrganizer(code:)`, kept until
    /// `lockOrganizer()`. Absent (nil) means organizer mode is locked, so a blob written
    /// before organizer mode decodes as locked. A secret: never log it.
    var organizerCode: String?
    /// Announcements already reported or sent here, so each is reported once per install.
    /// Bounded (`FriendFinderEngine.maxNotifiedAnnouncements`); empty when missing, so a
    /// blob written before this field decodes with nothing notified.
    var notifiedAnnouncements: [NotifiedAnnouncement]

    init(
        displayName: String = "",
        group: Group? = nil,
        knownFriends: [KnownFriend] = [],
        isSharing: Bool = true,
        sharingFlipsAt: Date? = nil,
        wasRunning: Bool = false,
        crowdSharing: Bool = false,
        organizerCode: String? = nil,
        notifiedAnnouncements: [NotifiedAnnouncement] = []
    ) {
        self.displayName = displayName
        self.group = group
        self.knownFriends = knownFriends
        self.isSharing = isSharing
        self.sharingFlipsAt = sharingFlipsAt
        self.wasRunning = wasRunning
        self.crowdSharing = crowdSharing
        self.organizerCode = organizerCode
        self.notifiedAnnouncements = notifiedAnnouncements
    }

    private enum CodingKeys: String, CodingKey {
        case displayName
        case group
        case knownFriends
        case isSharing
        case sharingFlipsAt = "sharingResumesAt"
        case wasRunning
        case crowdSharing
        case organizerCode
        case notifiedAnnouncements
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = PersistedState()
        displayName = try container.decodeIfPresent(String.self, forKey: .displayName) ?? defaults.displayName
        group = try container.decodeIfPresent(Group.self, forKey: .group)
        knownFriends = try container.decodeIfPresent([KnownFriend].self, forKey: .knownFriends) ?? defaults.knownFriends
        isSharing = try container.decodeIfPresent(Bool.self, forKey: .isSharing) ?? defaults.isSharing
        sharingFlipsAt = try container.decodeIfPresent(Date.self, forKey: .sharingFlipsAt)
        wasRunning = try container.decodeIfPresent(Bool.self, forKey: .wasRunning) ?? defaults.wasRunning
        crowdSharing = try container.decodeIfPresent(Bool.self, forKey: .crowdSharing) ?? defaults.crowdSharing
        organizerCode = try container.decodeIfPresent(String.self, forKey: .organizerCode)
        notifiedAnnouncements = try container.decodeIfPresent(
            [NotifiedAnnouncement].self, forKey: .notifiedAnnouncements
        ) ?? defaults.notifiedAnnouncements
    }
}

/// What `GroupStore.load()` found.
enum GroupStoreLoad: Equatable, Sendable {
    /// The stored state.
    case found(PersistedState)
    /// Definitely nothing stored (the item does not exist).
    case empty
    /// The store could not be read (for example the device has not been unlocked since
    /// boot). Something may be stored: the engine must not save until a later load succeeds.
    case unavailable
}

/// Where the engine keeps `PersistedState`. Called only from the engine's queue
/// (and once from the engine's `init`).
protocol GroupStore: AnyObject, Sendable {
    /// The stored state, definitely nothing, or "cannot tell now".
    func load() -> GroupStoreLoad
    /// Replaces the stored state.
    func save(_ state: PersistedState)
}
