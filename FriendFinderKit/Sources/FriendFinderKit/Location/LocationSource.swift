import Foundation

/// One position fix. `accuracyMeters` is the horizontal accuracy radius; it is shown to the user.
struct LocationFix: Sendable, Equatable {
    let coordinate: Coordinate
    let accuracyMeters: Double
    let timestamp: Date
}

enum LocationAuthorization: Sendable, Equatable {
    case notDetermined, denied, restricted, whenInUse, always
}

enum LocationEvent: Sendable, Equatable {
    case fix(LocationFix)
    /// Degrees clockwise from true north, 0..<360; nil = unavailable.
    case heading(Double?)
    case authorization(LocationAuthorization)
}

protocol LocationSource: AnyObject, Sendable {
    /// Set once, before start. Events may arrive on any thread, one at a time.
    func setEventHandler(_ handler: @escaping @Sendable (LocationEvent) -> Void)
    var authorization: LocationAuthorization { get }
    var lastFix: LocationFix? { get }
    func requestAuthorization()
    /// Starts location and heading updates; safe to call twice.
    func start()
    func stop()
}
