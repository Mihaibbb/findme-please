import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// The host process as the system reports it.
///
/// On iOS: battery level from `UIDevice`, foreground state from the `UIApplication`
/// did-become-active / did-enter-background notifications, and protected-data
/// availability from `UIApplication.isProtectedDataAvailable` and the protected-data
/// notifications. UIKit is touched only on the main thread; every reader gets a
/// lock-protected cache. Elsewhere (macOS tests): no battery, always active, protected
/// data always available and the protected-data observers never called.
///
/// Safe to create from any thread. Created on the main thread (the normal case, at
/// launch), the initial state is read before `init` returns; created elsewhere, it is
/// read on the next main-queue turn and the defaults (no battery, active, protected data
/// NOT available on iOS) apply until then. Inside an app extension, protected data is
/// reported unavailable, so nothing that depends on it runs there.
final class SystemAppEnvironment: AppEnvironment, @unchecked Sendable {
    // @unchecked: every mutable property is touched only under `lock`.
    private let lock = NSLock()
    private var battery: UInt8?
    private var active = true
    #if canImport(UIKit) && !os(watchOS)
    private var protectedDataAvailable = false
    #else
    private var protectedDataAvailable = true
    #endif
    private var observers: [@Sendable (AppLifecycleEvent) -> Void] = []
    private var protectedDataObservers: [@Sendable () -> Void] = []
    private var notificationTokens: [NSObjectProtocol] = []

    init() {
        #if canImport(UIKit) && !os(watchOS)
        if Thread.isMainThread {
            MainActor.assumeIsolated { setUpOnMain() }
        } else {
            DispatchQueue.main.async { [self] in
                MainActor.assumeIsolated { setUpOnMain() }
            }
        }
        #endif
    }

    deinit {
        lock.lock()
        let tokens = notificationTokens
        lock.unlock()
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
    }

    func batteryPercent() -> UInt8? {
        lock.lock()
        defer { lock.unlock() }
        return battery
    }

    var isAppActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return active
    }

    func addLifecycleObserver(_ observer: @escaping @Sendable (AppLifecycleEvent) -> Void) {
        lock.lock()
        observers.append(observer)
        lock.unlock()
    }

    var isProtectedDataAvailable: Bool {
        lock.lock()
        defer { lock.unlock() }
        return protectedDataAvailable
    }

    func addProtectedDataObserver(_ observer: @escaping @Sendable () -> Void) {
        lock.lock()
        protectedDataObservers.append(observer)
        lock.unlock()
    }

    #if canImport(UIKit) && !os(watchOS)
    @MainActor
    private func setUpOnMain() {
        let device = UIDevice.current
        if !device.isBatteryMonitoringEnabled {
            device.isBatteryMonitoringEnabled = true
        }
        updateBattery(device.batteryLevel)

        // `UIApplication.shared` is unavailable to app extensions; reach it by name and
        // only in an app, so this compiles and does nothing harmful inside an extension.
        if !Bundle.main.bundlePath.hasSuffix(".appex"),
           let application = UIApplication.value(forKey: "sharedApplication") as? UIApplication {
            setActive(application.applicationState != .background)
            setProtectedDataAvailable(application.isProtectedDataAvailable)
        }

        let center = NotificationCenter.default
        let tokens = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.lifecycleChanged(.didBecomeActive)
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.lifecycleChanged(.didEnterBackground)
            },
            center.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                self?.protectedDataBecameAvailable()
            },
            center.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setProtectedDataAvailable(false)
            },
            center.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.updateBattery(UIDevice.current.batteryLevel)
                }
            }
        ]
        lock.lock()
        notificationTokens = tokens
        lock.unlock()
    }

    private func updateBattery(_ level: Float) {
        // -1 when monitoring is off or the level is unknown (Simulator).
        let percent: UInt8? = level < 0 ? nil : UInt8((min(level, 1) * 100).rounded())
        lock.lock()
        battery = percent
        lock.unlock()
    }
    #endif

    private func setActive(_ value: Bool) {
        lock.lock()
        active = value
        lock.unlock()
    }

    private func setProtectedDataAvailable(_ value: Bool) {
        lock.lock()
        protectedDataAvailable = value
        lock.unlock()
    }

    /// Called on the main queue, so observers are called one at a time.
    private func protectedDataBecameAvailable() {
        lock.lock()
        protectedDataAvailable = true
        let current = protectedDataObservers
        lock.unlock()
        current.forEach { $0() }
    }

    /// Called on the main queue, so observers see one event at a time.
    private func lifecycleChanged(_ event: AppLifecycleEvent) {
        lock.lock()
        active = event == .didBecomeActive
        let current = observers
        lock.unlock()
        current.forEach { $0(event) }
    }
}
