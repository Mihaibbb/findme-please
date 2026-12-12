import Foundation

// Seeking: "te caută" (someone is looking for you) and "a văzut" (they saw the notice).

/// The search this user started.
public struct SeekState: Sendable, Equatable {
    public let friend: FriendID
    public let startedAt: Date
    /// Set when the friend's phone reported that its user saw the notice.
    public let seenAt: Date?

    public init(friend: FriendID, startedAt: Date, seenAt: Date?) {
        self.friend = friend
        self.startedAt = startedAt
        self.seenAt = seenAt
    }
}

/// Someone is looking for this user.
public struct IncomingSeek: Sendable, Equatable, Identifiable {
    public let from: FriendID
    public let receivedAt: Date
    public let acknowledged: Bool
    public var id: FriendID { from }

    public init(from: FriendID, receivedAt: Date, acknowledged: Bool) {
        self.from = from
        self.receivedAt = receivedAt
        self.acknowledged = acknowledged
    }
}
