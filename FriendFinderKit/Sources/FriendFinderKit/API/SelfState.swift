import Foundation

/// Where `SelfState.bestCoordinate` comes from.
public enum PositionSource: Sendable, Equatable {
    /// This phone's own location fix.
    case device
    /// Taken from a friend this phone hears right next to it, because its own fix is poor or
    /// missing. Show it as approximate ("poziție aproximativă, de la <nume>").
    case borrowed(from: FriendID)
}

/// This device's own position and heading.
public struct SelfState: Sendable, Equatable {
    /// Current position, if known.
    public let coordinate: Coordinate?
    /// Horizontal accuracy in meters.
    public let accuracyMeters: Double?
    /// The compass direction the phone points, in degrees clockwise from true north (from
    /// magnetic north while true north is unknown, before the first location fix), in 0..<360.
    ///
    /// It is the direction of the top edge of the phone held in portrait (the app is portrait
    /// only), measured in the horizontal plane: held flat, the way the top edge points; held
    /// upright with the screen towards you, Core Location's tilt compensation gives the way the
    /// back of the phone faces. Either way it is the direction you face when you look at the
    /// screen. To point at something at bearing `b` on screen, rotate by `b - headingDegrees`
    /// (`Geo.relativeAngle`).
    ///
    /// `nil` when there is no heading: the device has no compass, the finder is stopped,
    /// location permission was refused, or the compass gave no usable reading for more than
    /// 5 s (it needs calibrating, or there is magnetic interference). A shorter gap keeps the
    /// last value. The `me` stream carries heading changes at most 10 times per second.
    public let headingDegrees: Double?
    /// Time of the latest fix.
    public let updatedAt: Date?
    /// The compass's own estimate of its error, in degrees, for `headingDegrees` (the true
    /// direction is within about this many degrees either side); `nil` when unknown, and
    /// always when `headingDegrees` is `nil`.
    public let headingAccuracyDegrees: Double?
    /// `.device` normally. `.borrowed(from:)` while the engine uses a friend's position as
    /// this phone's own: the own fix is poor (none in 30 s, or worse than 100 m) and that
    /// friend, with a good fix, is heard directly within about 3 m. `coordinate` still holds
    /// the poor fix of the device, if any; prefer `bestCoordinate`.
    public let positionSource: PositionSource
    /// The friend's position used while `positionSource` is `.borrowed`; `nil` otherwise.
    public let borrowedCoordinate: Coordinate?
    /// Its accuracy in meters (at least 31): the friend's plus the Bluetooth uncertainty.
    public let borrowedAccuracyMeters: Double?

    /// The position to draw and measure from: the borrowed one while borrowing, else `coordinate`.
    public var bestCoordinate: Coordinate? { borrowedCoordinate ?? coordinate }
    /// The accuracy that goes with `bestCoordinate`.
    public var bestAccuracyMeters: Double? { borrowedCoordinate == nil ? accuracyMeters : borrowedAccuracyMeters }
    /// Whether `bestCoordinate` is a friend's position, not the device's own fix.
    public var isBorrowed: Bool { borrowedCoordinate != nil }

    /// Creates a state; all parameters default to `nil`.
    public init(
        coordinate: Coordinate? = nil,
        accuracyMeters: Double? = nil,
        headingDegrees: Double? = nil,
        updatedAt: Date? = nil,
        headingAccuracyDegrees: Double? = nil,
        positionSource: PositionSource = .device,
        borrowedCoordinate: Coordinate? = nil,
        borrowedAccuracyMeters: Double? = nil
    ) {
        self.coordinate = coordinate
        self.accuracyMeters = accuracyMeters
        self.headingDegrees = headingDegrees
        self.updatedAt = updatedAt
        self.headingAccuracyDegrees = headingAccuracyDegrees
        self.positionSource = positionSource
        self.borrowedCoordinate = borrowedCoordinate
        self.borrowedAccuracyMeters = borrowedAccuracyMeters
    }
}
