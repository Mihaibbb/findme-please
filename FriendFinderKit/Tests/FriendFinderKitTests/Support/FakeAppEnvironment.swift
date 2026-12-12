import Foundation
@testable import FriendFinderKit

/// An `AppEnvironment` driven by the test.
final class FakeAppEnvironment: AppEnvironment, @unchecked Sendable {
    private let lock = NSLock()
    private var battery: UInt8?
    private var active = true
    private var observers: [@Sendable (AppLifecycleEvent) -> Void] = []
    private var protectedDataAvailable = true
    private var protectedDataObservers: [@Sendable () -> Void] = []

    init(battery: UInt8? = 80) {
        self.battery = battery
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

    /// Changes `isProtectedDataAvailable` without telling any observer.
    func setProtectedDataAvailable(_ value: Bool) {
        lock.lock()
        protectedDataAvailable = value
        lock.unlock()
    }

    /// Makes protected data available and tells every protected-data observer, as an unlock does.
    func makeProtectedDataAvailable() {
        lock.lock()
        protectedDataAvailable = true
        let current = protectedDataObservers
        lock.unlock()
        current.forEach { $0() }
    }

    func setBattery(_ value: UInt8?) {
        lock.lock()
        battery = value
        lock.unlock()
    }

    /// Changes `isAppActive` without telling any observer.
    func setActiveWithoutEvent(_ value: Bool) {
        lock.lock()
        active = value
        lock.unlock()
    }

    /// Changes `isAppActive` and tells every observer.
    func send(_ event: AppLifecycleEvent) {
        lock.lock()
        active = event == .didBecomeActive
        let current = observers
        lock.unlock()
        current.forEach { $0(event) }
    }
}
