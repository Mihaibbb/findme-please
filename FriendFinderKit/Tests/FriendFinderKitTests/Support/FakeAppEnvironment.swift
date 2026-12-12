import Foundation
@testable import FriendFinderKit

/// An `AppEnvironment` driven by the test.
final class FakeAppEnvironment: AppEnvironment, @unchecked Sendable {
    private let lock = NSLock()
    private var battery: UInt8?
    private var active = true
    private var observers: [@Sendable (AppLifecycleEvent) -> Void] = []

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

    func setBattery(_ value: UInt8?) {
        lock.lock()
        battery = value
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
