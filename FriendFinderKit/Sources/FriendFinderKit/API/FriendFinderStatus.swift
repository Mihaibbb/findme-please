import Foundation

/// State of the Bluetooth radio and permission.
public enum BluetoothStatus: Sendable, Equatable {
    case unknown, unsupported, unauthorized, poweredOff, ready
}

/// State of the location permission.
public enum LocationPermission: Sendable, Equatable {
    case notDetermined, denied, whenInUse, always
}

/// The group this device is in.
public struct GroupSummary: Sendable, Equatable {
    /// The group's public tag.
    public let tag: GroupTag
    /// This device's member identifier.
    public let myID: FriendID

    /// Creates a summary.
    public init(tag: GroupTag, myID: FriendID) {
        self.tag = tag
        self.myID = myID
    }
}

/// Permissions, connectivity and group status.
public struct FriendFinderStatus: Sendable, Equatable {
    /// Whether `start()` completed and `stop()` was not called since.
    public var isRunning: Bool
    /// Bluetooth radio state.
    public var bluetooth: BluetoothStatus
    /// Location permission state.
    public var location: LocationPermission
    /// True after a recent successful publish or fetch.
    public var internetReachable: Bool
    /// Number of open Bluetooth links.
    public var nearbyLinkCount: Int
    /// Whether this device currently shares its position.
    public var isSharing: Bool
    /// When sharing flips back, if scheduled.
    public var sharingResumesAt: Date?
    /// The name other members see.
    public var displayName: String
    /// The current group; `nil` when in none.
    public var group: GroupSummary?

    /// Creates a status; defaults are false, .unknown, .notDetermined, false, 0, true, nil, "", nil.
    public init(
        isRunning: Bool = false,
        bluetooth: BluetoothStatus = .unknown,
        location: LocationPermission = .notDetermined,
        internetReachable: Bool = false,
        nearbyLinkCount: Int = 0,
        isSharing: Bool = true,
        sharingResumesAt: Date? = nil,
        displayName: String = "",
        group: GroupSummary? = nil
    ) {
        self.isRunning = isRunning
        self.bluetooth = bluetooth
        self.location = location
        self.internetReachable = internetReachable
        self.nearbyLinkCount = nearbyLinkCount
        self.isSharing = isSharing
        self.sharingResumesAt = sharingResumesAt
        self.displayName = displayName
        self.group = group
    }
}
