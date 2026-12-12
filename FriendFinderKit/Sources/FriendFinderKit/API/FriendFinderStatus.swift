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
    /// Crowd feature: the user's choice from `setCrowdSharing(_:)`, remembered across launches.
    /// Reports go out only while it is on, the finder runs with a crowd service, and location
    /// is permitted.
    public var isCrowdSharing: Bool
    /// Crowd feature: whether a `CrowdService` was supplied, so crowd counts can arrive.
    public var crowdAvailable: Bool
    /// Crowd feature: roughly how many other phones running the app are around: the distinct
    /// Bluetooth mesh sessions this device heard a frame from in the last 60 seconds, any
    /// group or none (a running phone in no group repeats its link greeting every 30 seconds,
    /// so it stays counted). A local estimate; nothing leaves the device for it. Phones out of
    /// Bluetooth range, or not running the finder, are not counted. 0 when not running.
    public var nearbyPhoneCount: Int
    /// Organizer mode: whether `FriendFinder.unlockOrganizer(code:)` succeeded and
    /// `lockOrganizer()` was not called since; remembered across launches.
    public var isOrganizer: Bool
    /// Whether a `VenueService` was supplied, so places, statistics and backend announcements
    /// can work.
    public var venueAvailable: Bool
    /// Whether an organizer public key is configured, so announcements can be shown and sent.
    public var announcementsAvailable: Bool
    /// Whether joining a group by bringing two phones together works on this finder. The app
    /// shows its "prin apropiere" entries only when this is true, so a build whose engine does
    /// not do pairing yet has no button that leads nowhere.
    public var pairingAvailable: Bool

    /// Creates a status; defaults are false, .unknown, .notDetermined, false, 0, true, nil, "",
    /// nil, false, false, 0, false, false, false, false.
    public init(
        isRunning: Bool = false,
        bluetooth: BluetoothStatus = .unknown,
        location: LocationPermission = .notDetermined,
        internetReachable: Bool = false,
        nearbyLinkCount: Int = 0,
        isSharing: Bool = true,
        sharingResumesAt: Date? = nil,
        displayName: String = "",
        group: GroupSummary? = nil,
        isCrowdSharing: Bool = false,
        crowdAvailable: Bool = false,
        nearbyPhoneCount: Int = 0,
        isOrganizer: Bool = false,
        venueAvailable: Bool = false,
        announcementsAvailable: Bool = false,
        pairingAvailable: Bool = false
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
        self.isCrowdSharing = isCrowdSharing
        self.crowdAvailable = crowdAvailable
        self.nearbyPhoneCount = nearbyPhoneCount
        self.isOrganizer = isOrganizer
        self.venueAvailable = venueAvailable
        self.announcementsAvailable = announcementsAvailable
        self.pairingAvailable = pairingAvailable
    }
}
