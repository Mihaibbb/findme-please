import CoreLocation
import Foundation

/// `LocationSource` backed by `CLLocationManager`, configured to keep delivering
/// fixes while the phone is locked and still. Safe to create and call from any thread;
/// every use of the manager happens on the main thread.
final class CoreLocationSource: NSObject, LocationSource, CLLocationManagerDelegate, @unchecked Sendable {
    /// Fixes older than this when they arrive are cached ones and are dropped.
    static let maxFixAge: TimeInterval = 30

    private let clock: WallClock

    // Guarded by `lock`; readable from any thread.
    private let lock = NSLock()
    private var handler: (@Sendable (LocationEvent) -> Void)?
    private var storedAuthorization: LocationAuthorization = .notDetermined
    private var storedLastFix: LocationFix?

    // Touched on the main thread only.
    private var manager: CLLocationManager?
    private var isRunning = false
    private var wantsAlways = false
    private var warnedAboutBackgroundMode = false

    init(clock: WallClock = SystemWallClock()) {
        self.clock = clock
        super.init()
        onMain { [self] in
            let manager = CLLocationManager()
            manager.delegate = self
            self.manager = manager
            publishAuthorization(Self.authorization(for: manager.authorizationStatus), emit: false)
        }
    }

    // MARK: LocationSource

    func setEventHandler(_ handler: @escaping @Sendable (LocationEvent) -> Void) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    var authorization: LocationAuthorization {
        lock.lock()
        defer { lock.unlock() }
        return storedAuthorization
    }

    var lastFix: LocationFix? {
        lock.lock()
        defer { lock.unlock() }
        return storedLastFix
    }

    func requestAuthorization() {
        onMain { [self] in
            wantsAlways = true
            advanceAuthorizationRequest()
        }
    }

    func start() {
        onMain { [self] in
            guard !isRunning, let manager else { return }
            isRunning = true
            configure(manager)
            manager.startUpdatingLocation()
            #if os(iOS)
            manager.startUpdatingHeading()
            #endif
        }
    }

    func stop() {
        onMain { [self] in
            guard isRunning, let manager else { return }
            isRunning = false
            manager.stopUpdatingLocation()
            #if os(iOS)
            manager.stopUpdatingHeading()
            #endif
        }
    }

    // MARK: Pure decisions

    static func authorization(for status: CLAuthorizationStatus) -> LocationAuthorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .authorizedAlways: return .always
        case .authorizedWhenInUse: return .whenInUse
        @unknown default: return .denied
        }
    }

    /// Negative accuracy means the coordinate is invalid; old fixes are cached ones.
    /// Everything else is delivered, however inaccurate.
    static func shouldDeliver(horizontalAccuracy: Double, timestamp: Date, now: Date) -> Bool {
        guard horizontalAccuracy >= 0 else { return false }
        return now.timeIntervalSince(timestamp) <= maxFixAge
    }

    /// True heading when valid, else magnetic; nil when the accuracy is negative
    /// (compass uncalibrated) or neither value is valid. Result is in 0..<360.
    static func selectHeading(trueHeading: Double, magneticHeading: Double, accuracy: Double) -> Double? {
        guard accuracy >= 0 else { return nil }
        let raw = trueHeading >= 0 ? trueHeading : magneticHeading
        guard raw >= 0, raw.isFinite else { return nil }
        let wrapped = raw.truncatingRemainder(dividingBy: 360)
        return wrapped
    }

    // MARK: Delegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        publishAuthorization(Self.authorization(for: manager.authorizationStatus), emit: true)
        advanceAuthorizationRequest()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let now = clock.now()
        for location in locations {
            guard Self.shouldDeliver(horizontalAccuracy: location.horizontalAccuracy,
                                     timestamp: location.timestamp, now: now) else { continue }
            let fix = LocationFix(
                coordinate: Coordinate(latitude: location.coordinate.latitude,
                                       longitude: location.coordinate.longitude),
                accuracyMeters: location.horizontalAccuracy,
                timestamp: location.timestamp)
            lock.lock()
            storedLastFix = fix
            lock.unlock()
            deliver(.fix(fix))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Log.location.error("Location manager failed: \(error.localizedDescription, privacy: .public)")
    }

    #if os(iOS)
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        deliver(.heading(Self.selectHeading(trueHeading: newHeading.trueHeading,
                                            magneticHeading: newHeading.magneticHeading,
                                            accuracy: newHeading.headingAccuracy)))
    }
    #endif

    // MARK: Private

    private func onMain(_ work: @escaping @Sendable () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func configure(_ manager: CLLocationManager) {
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
        #if os(iOS)
        manager.headingFilter = 2
        manager.showsBackgroundLocationIndicator = true
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        if modes.contains("location") {
            manager.allowsBackgroundLocationUpdates = true
        } else if !warnedAboutBackgroundMode {
            warnedAboutBackgroundMode = true
            Log.location.warning("UIBackgroundModes lacks 'location'; background location updates are disabled")
        }
        #endif
    }

    /// Asks When-In-Use first; once granted, asks Always. Main thread only.
    private func advanceAuthorizationRequest() {
        guard wantsAlways, let manager else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            wantsAlways = false
            #if os(iOS)
            manager.requestAlwaysAuthorization()
            #endif
        default:
            wantsAlways = false
        }
    }

    private func publishAuthorization(_ value: LocationAuthorization, emit: Bool) {
        lock.lock()
        let changed = storedAuthorization != value
        storedAuthorization = value
        lock.unlock()
        if emit && changed { deliver(.authorization(value)) }
    }

    private func deliver(_ event: LocationEvent) {
        lock.lock()
        let handler = self.handler
        lock.unlock()
        handler?(event)
    }
}
