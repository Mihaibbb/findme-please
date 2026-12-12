import Foundation

/// What this phone's UWB radio can do. All `false` on a phone without UWB and on macOS.
struct PrecisionCapabilities: Sendable, Equatable {
    /// Precise distance to a peer (`NIDeviceCapability.supportsPreciseDistanceMeasurement`).
    var supportsDistance: Bool
    /// Direction to a peer without the camera (`supportsDirectionMeasurement`).
    /// `false` on iPhone 14 and later.
    var supportsDirection: Bool
    /// Direction with the camera's help (`supportsCameraAssistance`).
    var supportsCameraAssistance: Bool

    static let none = PrecisionCapabilities(
        supportsDistance: false,
        supportsDirection: false,
        supportsCameraAssistance: false
    )
}

/// A fresh local discovery token and the generation of the radio session that owns it.
struct PrecisionLocalToken: Sendable, Equatable {
    /// The discovery token, archived for the peer.
    let data: Data
    /// Identifies the radio session the token belongs to. Every event that session produces
    /// carries the same number; a later `makeLocalToken()` returns a larger one.
    let generation: UInt64
}

/// Why the radio ended a session, as far as it matters for what to do next.
enum PrecisionRangingFailure: Sendable, Equatable {
    /// The user did not allow Nearby Interaction (`NIError.userDidNotAllow`). Retrying is
    /// pointless until they change the setting.
    case permissionDenied
    /// Camera assistance cannot run (`NIError.invalidARConfiguration`, for example with camera
    /// access denied). A session without camera assistance can still measure distance.
    case cameraAssistanceUnavailable
    /// Anything else; a fresh session may work.
    case other
}

/// What the ranging radio reports.
enum PrecisionRangingEvent: Sendable, Equatable {
    /// One update about the peer. `directionDegrees` follows `PrecisionReading.directionDegrees`.
    case measurement(distanceMeters: Double?, directionDegrees: Double?)
    /// The peer was not heard for a while or left; the radio keeps trying while the peer's
    /// session is alive.
    case peerLost
    /// The system paused the session (app in background, another app took the radio).
    case suspended
    /// The system allowed the session again; it was re-run with the same peer.
    case resumed
    /// The session is dead. Ranging again needs a fresh token exchange.
    case invalidated(PrecisionRangingFailure)
}

/// The seam over the UWB radio, so the state machine runs in tests on macOS.
///
/// Implementations are safe to call from any thread. The handler is called on a queue
/// of the implementation's choosing, never while a method of this protocol is running on the
/// caller's thread; it must hop to its owner's queue itself.
protocol PrecisionRanging: AnyObject, Sendable {
    var capabilities: PrecisionCapabilities { get }

    /// Ends any current session, starts a fresh one and returns its discovery token, archived
    /// for the peer, with the session's generation. `nil` when the phone has no UWB or the
    /// session cannot be made.
    func makeLocalToken() -> PrecisionLocalToken?

    /// Runs the current session against the peer's archived token. Returns `false` when there
    /// is no session (call `makeLocalToken()` first) or the token does not decode.
    /// `cameraAssistance` is ignored on a phone that does not support it.
    func begin(peerToken: Data, cameraAssistance: Bool) -> Bool

    /// Ends the current session, if any. No new events are produced for it, but events already
    /// handed to the handler's queue may still arrive; their generation tells them apart.
    func stop()

    /// `handler` gets each event with the generation of the session that produced it.
    func setHandler(_ handler: @escaping @Sendable (_ event: PrecisionRangingEvent, _ generation: UInt64) -> Void)

    /// Makes the system ask for the Nearby Interaction permission now, so that ranging can
    /// start by itself later. Does nothing when the phone has no UWB.
    func primePermission()
}

extension PrecisionRanging {
    func primePermission() {}
}

/// Converts Nearby Interaction directions to `PrecisionReading.directionDegrees`.
/// Pure and outside the `#if`, so it is tested on macOS.
enum PrecisionGeometry {
    /// Degrees clockwise from the phone's top edge, in -180..<180, from a unit direction vector
    /// in Nearby Interaction's device frame. `nil` when a component is not finite or the
    /// vector is zero.
    ///
    /// Device frame, from Apple's documentation of `NINearbyObject.direction` ("Interpret
    /// Direction"): as the user looks at the screen, +x extends to the right, +y upward (toward
    /// the top edge) and -z away from the user (out of the back, where the rear camera looks).
    ///
    /// The horizontal "ahead" of a phone held flat is +y; of a phone held upright it is -z.
    /// Tilted by t between the two (0 = flat, 90° = upright, no roll), ahead is
    /// f = cos t·y - sin t·z, and x stays horizontal. A friend at the phone's height at angle a
    /// clockwise from ahead lies at sin a·x + cos a·f, so x = sin a, y = cos a·cos t,
    /// z = -cos a·sin t. Hence |cos a| = sqrt(y² + z²) and, because y - z = cos a·(cos t + sin t)
    /// with cos t + sin t ≥ 1, cos a has the sign of y - z. So
    /// a = atan2(x, sign(y - z)·sqrt(y² + z²)), whatever the tilt. A friend above or below
    /// this phone puts the vertical part into the "ahead" magnitude and shrinks |a|.
    static func degrees(directionX x: Float, y: Float, z: Float) -> Double? {
        let x = Double(x), y = Double(y), z = Double(z)
        guard x.isFinite, y.isFinite, z.isFinite else { return nil }
        let length = (x * x + y * y + z * z).squareRoot()
        guard length > 1e-6 else { return nil }
        let lateral = x / length
        let aheadMagnitude = ((y * y + z * z).squareRoot()) / length
        let ahead = (y - z) >= 0 ? aheadMagnitude : -aheadMagnitude
        return normalized(atan2(lateral, ahead) * 180 / .pi)
    }

    /// Degrees from `NINearbyObject.horizontalAngle` (radians). Apple documents only "the
    /// azimuthal direction"; its samples treat it like asin(direction.x), so positive is to
    /// the right, which is clockwise. To be confirmed on two iPhones.
    static func degrees(horizontalAngleRadians radians: Float) -> Double? {
        let value = Double(radians)
        guard value.isFinite else { return nil }
        return normalized(value * 180 / .pi)
    }

    /// Wraps any finite angle into -180..<180.
    static func normalized(_ degrees: Double) -> Double {
        var value = degrees.truncatingRemainder(dividingBy: 360)
        if value >= 180 { value -= 360 }
        if value < -180 { value += 360 }
        return value
    }
}

/// Ranging on a phone without UWB, and on macOS: every capability is `false`, no token.
final class UnsupportedRanging: PrecisionRanging {
    var capabilities: PrecisionCapabilities { .none }
    func makeLocalToken() -> PrecisionLocalToken? { nil }
    func begin(peerToken: Data, cameraAssistance: Bool) -> Bool { false }
    func stop() {}
    func setHandler(_ handler: @escaping @Sendable (_ event: PrecisionRangingEvent, _ generation: UInt64) -> Void) {}
}

/// The ranging radio for this platform: Nearby Interaction on iOS, `UnsupportedRanging` elsewhere.
func makePrecisionRanging() -> any PrecisionRanging {
    #if canImport(NearbyInteraction) && os(iOS)
    return NearbyInteractionRanging()
    #else
    return UnsupportedRanging()
    #endif
}
