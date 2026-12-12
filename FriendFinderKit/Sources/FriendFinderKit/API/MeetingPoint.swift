import Foundation

// Meeting point ("Ne vedem aici"): one place that every member of a group sees on the map.
//
// Any member can set it, for example with a long press on the map. It reaches every phone of
// the group over Bluetooth and over the internet, sealed under the group key like a position:
// no server knows it exists. A group has at most one meeting point at a time, and the newest
// one wins.

/// The group's meeting point.
public struct MeetingPoint: Sendable, Equatable, Identifiable {
    /// Identifies this point: the same member setting the point at the same instant gives the
    /// same ID on every phone. A new point, even in the same place, has a new ID.
    public var id: String {
        // `Int64(exactly:)`: a date that is NaN or out of range must not crash a view that reads `id`.
        let millis = Int64(exactly: (setAt.timeIntervalSince1970 * 1000).rounded()) ?? 0
        return "\(setBy)-\(millis)"
    }

    /// Where the group meets.
    public let coordinate: Coordinate
    /// A short text set with the point (at most 32 bytes of UTF-8), or `nil` when there is none.
    public let label: String?
    /// The member who set the point. Another member may have carried it to this phone.
    public let setBy: FriendID
    /// `true` when this phone's user set the point.
    public let isMine: Bool
    /// When `setBy` set the point, by the clock of that phone.
    public let setAt: Date
    /// When the point disappears by itself (six hours after `setAt`).
    public let expiresAt: Date

    public init(
        coordinate: Coordinate,
        label: String?,
        setBy: FriendID,
        isMine: Bool,
        setAt: Date,
        expiresAt: Date
    ) {
        self.coordinate = coordinate
        self.label = label
        self.setBy = setBy
        self.isMine = isMine
        self.setAt = setAt
        self.expiresAt = expiresAt
    }
}
