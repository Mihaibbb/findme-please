import Foundation

enum AppLifecycleEvent: Sendable, Equatable {
    case didBecomeActive
    case didEnterBackground
}

/// What the package needs to know about the host process: battery level, whether the
/// app is in front and whether protected data can be read. Injectable so tests need no UIKit.
protocol AppEnvironment: AnyObject, Sendable {
    /// Battery percent, 0–100. nil when the platform gives none.
    func batteryPercent() -> UInt8?

    /// False while the app is in the background.
    var isAppActive: Bool { get }

    /// Adds an observer. Observers are called on an arbitrary thread, one event at a time,
    /// and live as long as the environment does.
    func addLifecycleObserver(_ observer: @escaping @Sendable (AppLifecycleEvent) -> Void)

    /// Whether files and Keychain items protected by the device passcode can be read now.
    /// False on a locked iPhone, and always false before the first unlock after a boot;
    /// true where the platform has no such protection (macOS).
    var isProtectedDataAvailable: Bool { get }

    /// Adds an observer called once each time protected data becomes available (the device
    /// was unlocked). Called on an arbitrary thread; lives as long as the environment does.
    func addProtectedDataObserver(_ observer: @escaping @Sendable () -> Void)
}
