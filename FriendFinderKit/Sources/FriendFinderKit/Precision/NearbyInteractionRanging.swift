#if canImport(NearbyInteraction) && os(iOS)
import Foundation
import NearbyInteraction
import os
import simd

/// `PrecisionRanging` over Nearby Interaction (UWB), one peer session at a time.
///
/// Concurrency: one private serial queue owns the `NISession` and every mutable property, and
/// is also the session's `delegateQueue`. Public methods enter it with `sync` (inline when
/// already on it), so they are safe from any thread. The queue is never the main queue: the
/// engine calls in from its own queue with `sync`, and the main thread enters the engine's
/// queue with `sync`, so hopping to main here could deadlock. Nothing in the headers ties
/// `NISession` to the main thread (`delegateQueue` accepts any queue).
/// Events go to the handler asynchronously on a second serial queue, in order, so a handler
/// that waits for its owner's queue cannot deadlock against a call coming the other way.
/// Each event carries the generation of the session that produced it, because an event can
/// still be on its way after that session was replaced or stopped.
final class NearbyInteractionRanging: NSObject, PrecisionRanging, NISessionDelegate, @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable.

    let capabilities: PrecisionCapabilities

    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.precision.ni")
    private let queueKey = DispatchSpecificKey<Void>()
    private let callbackQueue = DispatchQueue(label: "app.findme.FriendFinderKit.precision.ni.events")

    // MARK: Queue-confined state

    private var session: NISession?
    /// Only there to bring up the permission question; see `primePermission()`.
    private var primer: NISession?
    /// The generation of `session`; the last one handed out when there is no session.
    private var generation: UInt64 = 0
    private var peerToken: NIDiscoveryToken?
    private var configuration: NINearbyPeerConfiguration?
    private var handler: (@Sendable (PrecisionRangingEvent, UInt64) -> Void)?

    override init() {
        let device = NISession.deviceCapabilities
        capabilities = PrecisionCapabilities(
            supportsDistance: device.supportsPreciseDistanceMeasurement,
            supportsDirection: device.supportsDirectionMeasurement,
            supportsCameraAssistance: device.supportsCameraAssistance
        )
        super.init()
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        session?.delegate = nil
        session?.invalidate()
    }

    // MARK: PrecisionRanging

    func makeLocalToken() -> PrecisionLocalToken? {
        guard capabilities.supportsDistance else { return nil }
        return sync {
            endSession()
            let session = NISession()
            session.delegateQueue = queue
            session.delegate = self
            guard let token = session.discoveryToken,
                  let archived = try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true) else {
                session.delegate = nil
                session.invalidate()
                Log.precision.error("no discovery token from a new session")
                return nil
            }
            self.session = session
            generation += 1
            return PrecisionLocalToken(data: archived, generation: generation)
        }
    }

    func begin(peerToken data: Data, cameraAssistance: Bool) -> Bool {
        let useCamera = cameraAssistance && capabilities.supportsCameraAssistance
        return sync {
            guard let session else { return false }
            guard let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: NIDiscoveryToken.self, from: data) else {
                Log.precision.error("peer discovery token does not decode")
                return false
            }
            let configuration = NINearbyPeerConfiguration(peerToken: token)
            configuration.isCameraAssistanceEnabled = useCamera
            peerToken = token
            self.configuration = configuration
            session.run(configuration)
            return true
        }
    }

    /// The system shows its permission question the first time any session runs. Running a
    /// throw-away session against its own token is enough to bring the question up.
    func primePermission() {
        queue.async { [weak self] in
            guard let self, self.primer == nil, NISession.deviceCapabilities.supportsPreciseDistanceMeasurement else { return }
            let primer = NISession()
            primer.delegateQueue = self.queue
            guard let token = primer.discoveryToken else { return }
            self.primer = primer
            primer.run(NINearbyPeerConfiguration(peerToken: token))
            self.queue.asyncAfter(deadline: .now() + 30) { [weak self] in
                self?.primer?.invalidate()
                self?.primer = nil
            }
        }
    }

    func stop() {
        sync { endSession() }
    }

    func setHandler(_ handler: @escaping @Sendable (_ event: PrecisionRangingEvent, _ generation: UInt64) -> Void) {
        sync { self.handler = handler }
    }

    // MARK: NISessionDelegate (called on `queue`)

    func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
        guard session === self.session else { return }
        let object = nearbyObjects.first { $0.discoveryToken == peerToken } ?? nearbyObjects.first
        guard let object else { return }
        let distance = object.distance.map(Double.init)
        emit(.measurement(distanceMeters: distance, directionDegrees: direction(of: object)))
    }

    func session(_ session: NISession, didRemove nearbyObjects: [NINearbyObject], reason: NINearbyObject.RemovalReason) {
        guard session === self.session else { return }
        switch reason {
        case .timeout:
            // The header: after a removal the peer is no longer ranged; "to retry interacting
            // with the peer, issue a new call to -runWithConfiguration:". The peer's session
            // may still be alive (it walked out of range), so try again.
            if let configuration { session.run(configuration) }
            Log.precision.info("peer timed out; re-running")
        case .peerEnded:
            // The peer invalidated its session; its token is dead. A new exchange is needed,
            // which the peer starts (or its stop packet ends this attempt).
            Log.precision.info("peer ended its session")
        @unknown default:
            Log.precision.info("peer removed for an unknown reason")
        }
        emit(.peerLost)
    }

    func sessionWasSuspended(_ session: NISession) {
        guard session === self.session else { return }
        Log.precision.info("session suspended")
        emit(.suspended)
    }

    func sessionSuspensionEnded(_ session: NISession) {
        guard session === self.session else { return }
        // The header: "A suspended session may be run again only after -sessionSuspensionEnded:
        // has been called. Restart a session by issuing a new call to -runWithConfiguration:."
        if let configuration { session.run(configuration) }
        Log.precision.info("session suspension ended; re-running")
        emit(.resumed)
    }

    func session(_ session: NISession, didInvalidateWith error: Error) {
        guard session === self.session else { return }
        let code = (error as NSError).code
        Log.precision.error("session invalidated, code \(code, privacy: .public)")
        let failure = Self.failure(from: error)
        // Emit first: `emit` stamps the generation of the session that is still current.
        emit(.invalidated(failure))
        self.session = nil
        peerToken = nil
        configuration = nil
    }

    // MARK: Helpers (on `queue`)

    /// Prefers the camera-assisted `horizontalAngle`, which is an azimuth in the horizontal
    /// plane; otherwise derives the angle from the direction vector (see `PrecisionGeometry`).
    private func direction(of object: NINearbyObject) -> Double? {
        if configuration?.isCameraAssistanceEnabled == true,
           let angle = object.horizontalAngle,
           let degrees = PrecisionGeometry.degrees(horizontalAngleRadians: angle) {
            return degrees
        }
        guard let vector = object.direction else { return nil }
        return PrecisionGeometry.degrees(directionX: vector.x, y: vector.y, z: vector.z)
    }

    /// The kind of failure behind an invalidation, for the session's next step.
    private static func failure(from error: Error) -> PrecisionRangingFailure {
        guard let error = error as? NIError else { return .other }
        switch error.code {
        case .userDidNotAllow: return .permissionDenied
        case .invalidARConfiguration: return .cameraAssistanceUnavailable
        default: return .other
        }
    }

    /// Invalidates the current session without telling the handler: the caller chose to end it.
    private func endSession() {
        if let session {
            session.delegate = nil
            session.invalidate()
        }
        session = nil
        peerToken = nil
        configuration = nil
    }

    private func emit(_ event: PrecisionRangingEvent) {
        guard let handler else { return }
        let generation = generation
        callbackQueue.async { handler(event, generation) }
    }

    private func sync<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return work() }
        return queue.sync(execute: work)
    }
}
#endif
