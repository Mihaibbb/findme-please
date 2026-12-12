import Foundation

/// A one-off event delivered on `FriendFinder.events`.
public enum FriendFinderEvent: Sendable, Equatable {
    /// A friend pinged this device.
    case pingReceived(from: FriendID, name: String, at: Date)
    /// An organizer announcement became complete and verified on this phone. Delivered once
    /// per announcement, and not for announcements this phone sent.
    case announcementReceived(Announcement)
    /// A friend started looking for this user. Once per search.
    case seekReceived(from: FriendID)
    /// A friend's phone reported that its user saw this user's search notice. Once per search.
    case seekSeen(by: FriendID)
}
