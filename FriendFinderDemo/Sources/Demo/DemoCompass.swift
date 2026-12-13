import CoreLocation
import Foundation

/// The heading of the demo phone (`DemoFriendFinder`). Nothing in the demo turns by itself: on a
/// phone with a compass this is the real compass (so the dial, the arrows and the cone follow the
/// hand), and where there is none (the simulator, previews) it is a fixed direction.
///
/// The compass is started on the first read, not when the demo finder is made, so previews that
/// never ask for a heading do not start one. Heading needs no location permission (it is the
/// magnetic direction; the true one is used when Core Location has it).
final class DemoCompass: NSObject, CLLocationManagerDelegate, @unchecked Sendable {
    struct Reading: Equatable {
        /// Degrees clockwise from north, 0..<360.
        let degrees: Double
        /// The compass's own error estimate in degrees; `nil` for the fixed direction.
        let accuracy: Double?
    }

    /// What a phone with no compass shows: still, pointing a little east of north.
    static let fixed = Reading(degrees: 40, accuracy: nil)

    private let lock = NSLock()
    private var latest: Reading?
    private var started = false
    private var manager: CLLocationManager?

    /// The direction to show now: the last good compass reading, else the fixed one.
    func reading() -> Reading {
        lock.lock()
        let shouldStart = !started
        started = true
        let reading = latest ?? Self.fixed
        lock.unlock()
        if shouldStart {
            DispatchQueue.main.async { [self] in start() }
        }
        return reading
    }

    /// Main thread only.
    private func start() {
        guard CLLocationManager.headingAvailable() else { return }
        let manager = CLLocationManager()
        manager.delegate = self
        manager.headingFilter = 1
        // The app is portrait only: 0 is the top edge of the phone pointing north.
        manager.headingOrientation = .portrait
        lock.lock()
        self.manager = manager
        lock.unlock()
        manager.startUpdatingHeading()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        // A negative accuracy means the compass needs calibrating: keep the last good reading.
        guard newHeading.headingAccuracy >= 0 else { return }
        let raw = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        guard raw >= 0, raw.isFinite else { return }
        let reading = Reading(degrees: raw.truncatingRemainder(dividingBy: 360), accuracy: newHeading.headingAccuracy)
        lock.lock()
        latest = reading
        lock.unlock()
    }
}
