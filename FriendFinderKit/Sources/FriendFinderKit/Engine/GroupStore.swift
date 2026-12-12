import Foundation

/// Everything the engine keeps across launches, stored as one small blob.
///
/// Holds the group key: never log it, never print it.
struct PersistedState: Codable, Equatable, Sendable {
    struct Group: Codable, Equatable, Sendable {
        /// The 32-byte group key.
        var key: Data
        /// This phone's member ID in the group.
        var memberID: UInt64
        /// Name of the member whose invite this phone scanned; this phone's own name when it created the group.
        var inviterName: String
    }

    struct KnownFriend: Codable, Equatable, Sendable {
        var memberID: UInt64
        var name: String
    }

    var displayName: String
    var group: Group?
    var knownFriends: [KnownFriend]
    var isSharing: Bool
    /// When a pause ends; nil when sharing or paused until changed.
    var sharingResumesAt: Date?
    /// True between `start()` and `stop()`, so a relaunch by iOS restarts the transports.
    var wasRunning: Bool

    init(
        displayName: String = "",
        group: Group? = nil,
        knownFriends: [KnownFriend] = [],
        isSharing: Bool = true,
        sharingResumesAt: Date? = nil,
        wasRunning: Bool = false
    ) {
        self.displayName = displayName
        self.group = group
        self.knownFriends = knownFriends
        self.isSharing = isSharing
        self.sharingResumesAt = sharingResumesAt
        self.wasRunning = wasRunning
    }
}

/// Where the engine keeps `PersistedState`. Called only from the engine's queue.
protocol GroupStore: AnyObject, Sendable {
    /// The stored state, or nil when there is none or it cannot be read.
    func load() -> PersistedState?
    /// Replaces the stored state.
    func save(_ state: PersistedState)
}
