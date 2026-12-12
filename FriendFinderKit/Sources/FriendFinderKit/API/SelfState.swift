import Foundation

/// This device's own position and heading.
public struct SelfState: Sendable, Equatable {
    /// Current position, if known.
    public let coordinate: Coordinate?
    /// Horizontal accuracy in meters.
    public let accuracyMeters: Double?
    /// Heading in degrees clockwise from true north, 0..<360; `nil` when the device gives none.
    public let headingDegrees: Double?
    /// Time of the latest fix.
    public let updatedAt: Date?

    /// Creates a state; all parameters default to `nil`.
    public init(
        coordinate: Coordinate? = nil,
        accuracyMeters: Double? = nil,
        headingDegrees: Double? = nil,
        updatedAt: Date? = nil
    ) {
        self.coordinate = coordinate
        self.accuracyMeters = accuracyMeters
        self.headingDegrees = headingDegrees
        self.updatedAt = updatedAt
    }
}
