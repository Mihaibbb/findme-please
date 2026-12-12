import Foundation

/// One position fix. `accuracyMeters` is the horizontal accuracy radius; it is shown to the user.
struct LocationFix: Sendable, Equatable {
    let coordinate: Coordinate
    let accuracyMeters: Double
    let timestamp: Date
}

/// One usable compass reading.
struct HeadingReading: Sendable, Equatable {
    /// Degrees clockwise from true north (magnetic north when true north is unknown), 0..<360,
    /// of the direction the top edge of the phone points in portrait (see
    /// `SelfState.headingDegrees`).
    let degrees: Double
    /// The compass's own estimate of its error, in degrees; nil when it gives none.
    let accuracyDegrees: Double?
}

enum LocationAuthorization: Sendable, Equatable {
    case notDetermined, denied, restricted, whenInUse, always
}

enum LocationEvent: Sendable, Equatable {
    case fix(LocationFix)
    /// A compass reading; nil when this reading has no usable direction (Core Location gave a
    /// negative accuracy: the compass needs calibrating, or there is magnetic interference).
    /// The engine keeps the last direction through a short run of such readings.
    case heading(HeadingReading?)
    /// No heading can come: the device has no compass, or heading updates were refused.
    case headingUnavailable
    case authorization(LocationAuthorization)
}

protocol LocationSource: AnyObject, Sendable {
    /// Set once, before start. Events may arrive on any thread, one at a time.
    func setEventHandler(_ handler: @escaping @Sendable (LocationEvent) -> Void)
    var authorization: LocationAuthorization { get }
    var lastFix: LocationFix? { get }
    func requestAuthorization()
    /// Starts location updates and, while heading is active (`setHeadingActive`), heading
    /// updates; safe to call twice.
    func start()
    /// Stops location and heading updates.
    func stop()
    /// Heading updates run while location updates run and this is true. The engine sets it
    /// to whether the app is in the foreground (nobody looks at a compass in the background).
    /// True until set.
    func setHeadingActive(_ active: Bool)
}
