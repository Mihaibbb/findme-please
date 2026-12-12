import Foundation

// Precision finding: the last metres to a friend, measured by ultra-wideband (UWB) radios.
//
// GPS is good to 5–20 m, so under that distance a bearing computed from two fixes is noise.
// When two friends are close and both have the app open, their phones range each other with
// Nearby Interaction and report distance to the centimetre and, where the hardware can, a
// direction. Both phones need a UWB chip (iPhone 11 or later, not the SE).

/// Whether precision finding can run with the chosen friend right now.
public enum PrecisionAvailability: Sendable, Equatable {
    /// This phone has no UWB radio. Precision finding can never run on it.
    case unsupported
    /// Precision finding is not running; `reason` says why.
    case unavailable(reason: PrecisionUnavailableReason)
    /// A session with the friend is being set up or is running, but the friend's phone has not
    /// been measured in the last few seconds.
    case searching
    /// The friend's phone is being measured; `PrecisionState.reading` is current.
    case ranging
}

/// Why precision finding is not running.
public enum PrecisionUnavailableReason: Sendable, Equatable {
    /// The friend's phone has no UWB radio.
    case friendUnsupported
    /// The friend's phone did not answer, is busy finding someone else, stopped finding,
    /// or was not measured for a long time (out of range or out of sight).
    case friendNotReachable
    /// This app went to the background; precision finding runs only in the foreground.
    case appInBackground
    /// The friend's app is in the background.
    case friendAppInBackground
    /// The system refused or ended the ranging session (for example, permission denied).
    case sessionFailed
}

/// One measurement of a friend's phone.
public struct PrecisionReading: Sendable, Equatable {
    public let friend: FriendID
    /// Distance between the two phones in metres; `nil` when this update has none.
    public let distanceMeters: Double?
    /// Where the friend is, in degrees clockwise from the top edge of this phone, in -180..<180.
    ///
    /// 0 means "straight ahead": past the top edge of a phone held flat, or behind the back
    /// of a phone held upright (the way its camera looks). 90 is to the right, -90 to the left.
    /// The angle is in the horizontal plane; it is exact when the friend's phone is at about
    /// the same height as this one. `nil` when the hardware gives no direction in this update.
    public let directionDegrees: Double?
    /// `true` when this phone could give a direction if the person raised it so the camera sees
    /// the surroundings (camera assistance), and this update has no direction.
    public let directionNeedsCamera: Bool
    public let updatedAt: Date

    public init(
        friend: FriendID,
        distanceMeters: Double?,
        directionDegrees: Double?,
        directionNeedsCamera: Bool,
        updatedAt: Date
    ) {
        self.friend = friend
        self.distanceMeters = distanceMeters
        self.directionDegrees = directionDegrees
        self.directionNeedsCamera = directionNeedsCamera
        self.updatedAt = updatedAt
    }
}

/// The state of precision finding. At most one friend is found precisely at a time.
public struct PrecisionState: Sendable, Equatable {
    /// The friend being found, or the friend the last attempt was for (so `availability` can
    /// say why it ended). `nil` when no attempt was started or the user stopped it.
    public let friend: FriendID?
    /// When `friend` is `nil`: `.unsupported` on a phone without UWB (hide the feature),
    /// otherwise `.unavailable(reason: .friendNotReachable)`, which means only "not started".
    public let availability: PrecisionAvailability
    /// The latest measurement for `friend`. Kept while `availability` is `.searching` after a
    /// measurement, so the last known distance can be shown with its age; `nil` otherwise.
    public let reading: PrecisionReading?

    /// No attempt running on a phone that supports precision finding.
    public static let idle = PrecisionState(
        friend: nil,
        availability: .unavailable(reason: .friendNotReachable),
        reading: nil
    )

    /// `true` when no attempt was started or the user stopped it.
    public var isIdle: Bool { friend == nil }

    public init(friend: FriendID?, availability: PrecisionAvailability, reading: PrecisionReading?) {
        self.friend = friend
        self.availability = availability
        self.reading = reading
    }
}
