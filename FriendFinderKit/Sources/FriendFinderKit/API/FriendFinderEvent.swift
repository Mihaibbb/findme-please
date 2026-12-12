import Foundation

/// A one-off event delivered on `FriendFinder.events`.
public enum FriendFinderEvent: Sendable, Equatable {
    /// A friend pinged this device.
    case pingReceived(from: FriendID, name: String, at: Date)
}
