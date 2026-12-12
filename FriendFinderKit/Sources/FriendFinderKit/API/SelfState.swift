import Foundation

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

    /// Creates a state; all parameters default to `nil`.
    public init(
        coordinate: Coordinate? = nil,
        accuracyMeters: Double? = nil,
        headingDegrees: Double? = nil,
        updatedAt: Date? = nil,
        headingAccuracyDegrees: Double? = nil
    ) {
        self.coordinate = coordinate
        self.accuracyMeters = accuracyMeters
        self.headingDegrees = headingDegrees
        self.updatedAt = updatedAt
        self.headingAccuracyDegrees = headingAccuracyDegrees
    }
}
