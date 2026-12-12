import CoreLocation
import Foundation

/// `LocationSource` backed by `CLLocationManager`, configured to keep delivering
/// fixes while the phone is locked and still. Safe to create and call from any thread;
/// every use of the manager happens on the main thread.
///
/// Heading (iOS): heading updates start right after location updates whenever the device
/// has a compass (`CLLocationManager.headingAvailable()`) and heading is active (the app is
/// in the foreground, `setHeadingActive`), and stop with them. `headingOrientation` is
/// `.portrait` (the app is portrait only), so a reading is the direction the top edge of the
/// phone points; Core Location compensates for tilt, so it stays meaningful with the phone
/// held upright. Without a compass `.headingUnavailable` is delivered; a reading with a
/// negative accuracy, or a heading failure (`CLError.headingFailure`), as `.heading(nil)`.
///
/// When created off the main thread, the manager is set up by a block queued on main.
/// Calls that arrive before that block runs are not lost: `Control` records them and
/// they take effect once the manager exists.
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
    private var control = Control()
    private var warnedAboutBackgroundMode = false

    init(clock: WallClock = SystemWallClock()) {
        self.clock = clock
        super.init()
        onMain { [self] in
            let manager = CLLocationManager()
            manager.delegate = self
            self.manager = manager
            publishAuthorization(Self.authorization(for: manager.authorizationStatus), emit: false)
            perform(control.managerReady())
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
        onMain { [self] in perform(control.requestAuthorization()) }
    }

    func start() {
        onMain { [self] in perform(control.start()) }
    }

    func stop() {
        onMain { [self] in perform(control.stop()) }
    }

    func setHeadingActive(_ active: Bool) {
        onMain { [self] in perform(control.setHeadingActive(active)) }
    }

    // MARK: Pending intents

    /// What the manager must do next.
    enum Action: Equatable {
        case startUpdates
        case stopUpdates
        case startHeading
        case stopHeading
        /// Re-run the When-In-Use → Always sequence against the current status.
        case advanceAuthorization
    }

    /// The start/stop/authorization intents, kept apart from `CLLocationManager` so
    /// that calls made before the manager exists are remembered, not dropped. Main
    /// thread only (it lives in the source's main-thread state).
    struct Control: Equatable {
        private(set) var hasManager = false
        /// What the last `start()` / `stop()` asked for.
        private(set) var wantsRunning = false
        /// Whether location updates were started on the manager.
        private(set) var isRunning = false
        /// What the last `setHeadingActive(_:)` asked for (the app is in the foreground).
        private(set) var wantsHeading = true
        /// Whether heading updates were started on the manager (or found unavailable).
        private(set) var isHeadingRunning = false
        /// A `requestAuthorization()` whose When-In-Use → Always sequence is not done.
        var wantsAlways = false

        mutating func start() -> [Action] {
            wantsRunning = true
            return reconcileRunning()
        }

        mutating func stop() -> [Action] {
            wantsRunning = false
            return reconcileRunning()
        }

        mutating func setHeadingActive(_ active: Bool) -> [Action] {
            wantsHeading = active
            return reconcileRunning()
        }

        mutating func requestAuthorization() -> [Action] {
            wantsAlways = true
            return hasManager ? [.advanceAuthorization] : []
        }

        /// The manager now exists: applies every intent recorded before.
        mutating func managerReady() -> [Action] {
            guard !hasManager else { return [] }
            hasManager = true
            var actions = reconcileRunning()
            if wantsAlways { actions.append(.advanceAuthorization) }
            return actions
        }

        /// Location first, then heading: heading never runs without location updates.
        private mutating func reconcileRunning() -> [Action] {
            guard hasManager else { return [] }
            var actions: [Action] = []
            if wantsRunning != isRunning {
                isRunning = wantsRunning
                actions.append(isRunning ? .startUpdates : .stopUpdates)
            }
            let heading = isRunning && wantsHeading
            if heading != isHeadingRunning {
                isHeadingRunning = heading
                actions.append(heading ? .startHeading : .stopHeading)
            }
            return actions
        }
    }

    // MARK: Pure decisions

    enum AuthorizationRequest: Equatable {
        case whenInUse
        case always
    }

    struct AuthorizationStep: Equatable {
        /// What to ask the manager for now; nil means ask nothing.
        let request: AuthorizationRequest?
        /// Whether the sequence must continue at the next authorization change.
        let wantsAlways: Bool
    }

    /// The When-In-Use → Always sequence: given the current authorization and whether
    /// a `requestAuthorization()` is still in progress, what to request next.
    /// Asks When-In-Use first; once that is granted, asks Always and is done.
    static func nextAuthorizationStep(current: LocationAuthorization, wantsAlways: Bool) -> AuthorizationStep {
        guard wantsAlways else { return AuthorizationStep(request: nil, wantsAlways: false) }
        switch current {
        case .notDetermined:
            return AuthorizationStep(request: .whenInUse, wantsAlways: true)
        case .whenInUse:
            return AuthorizationStep(request: .always, wantsAlways: false)
        case .always, .denied, .restricted:
            return AuthorizationStep(request: nil, wantsAlways: false)
        }
    }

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

    /// The reading a `CLHeading` maps to: `selectHeading`, with the accuracy in degrees
    /// (`headingAccuracy`); nil when `selectHeading` gives nothing.
    static func headingReading(trueHeading: Double, magneticHeading: Double, accuracy: Double) -> HeadingReading? {
        guard let degrees = selectHeading(trueHeading: trueHeading, magneticHeading: magneticHeading, accuracy: accuracy) else {
            return nil
        }
        return HeadingReading(degrees: degrees, accuracyDegrees: accuracy.isFinite ? accuracy : nil)
    }

    // MARK: Delegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        publishAuthorization(Self.authorization(for: manager.authorizationStatus), emit: true)
        advanceAuthorizationRequest(manager)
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
        #if os(iOS)
        if (error as? CLError)?.code == .headingFailure {
            // Strong magnetic interference: no direction for now (the engine waits 5 s).
            deliver(.heading(nil))
        }
        #endif
    }

    #if os(iOS)
    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        deliver(.heading(Self.headingReading(trueHeading: newHeading.trueHeading,
                                             magneticHeading: newHeading.magneticHeading,
                                             accuracy: newHeading.headingAccuracy)))
    }
    #endif

    // MARK: Private

    /// Main thread only.
    private func perform(_ actions: [Action]) {
        guard let manager else { return }
        for action in actions {
            switch action {
            case .startUpdates:
                configure(manager)
                manager.startUpdatingLocation()
            case .stopUpdates:
                manager.stopUpdatingLocation()
            case .startHeading:
                startHeading(manager)
            case .stopHeading:
                #if os(iOS)
                manager.stopUpdatingHeading()
                #endif
            case .advanceAuthorization:
                advanceAuthorizationRequest(manager)
            }
        }
    }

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

    /// Starts heading updates when the device has a compass; otherwise says there is no
    /// heading. Main thread only.
    private func startHeading(_ manager: CLLocationManager) {
        #if os(iOS)
        guard CLLocationManager.headingAvailable() else {
            Log.location.info("heading unavailable on this device")
            deliver(.headingUnavailable)
            return
        }
        manager.headingFilter = 2
        // The app is portrait only: 0° is the top edge of the phone pointing north.
        manager.headingOrientation = .portrait
        manager.startUpdatingHeading()
        #else
        deliver(.headingUnavailable)
        #endif
    }

    /// Applies `nextAuthorizationStep` to the manager. Main thread only.
    private func advanceAuthorizationRequest(_ manager: CLLocationManager) {
        let step = Self.nextAuthorizationStep(
            current: Self.authorization(for: manager.authorizationStatus),
            wantsAlways: control.wantsAlways)
        control.wantsAlways = step.wantsAlways
        switch step.request {
        case .whenInUse?:
            manager.requestWhenInUseAuthorization()
        case .always?:
            #if os(iOS)
            manager.requestAlwaysAuthorization()
            #else
            break
            #endif
        case nil:
            break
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
