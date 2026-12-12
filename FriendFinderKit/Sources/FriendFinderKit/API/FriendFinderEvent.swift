import Foundation

/// A one-off event delivered on `FriendFinder.events`.
public enum FriendFinderEvent: Sendable, Equatable {
    /// A friend pinged this device.
    case pingReceived(from: FriendID, name: String, at: Date)
    /// An organizer announcement became complete and verified on this phone. Delivered once
    /// per announcement, and not for announcements this phone sent.
    case announcementReceived(Announcement)
}
