import Foundation

enum AppLifecycleEvent: Sendable, Equatable {
    case didBecomeActive
    case didEnterBackground
}

/// What the package needs to know about the host process: battery level and
/// whether the app is in front. Injectable so tests need no UIKit.
protocol AppEnvironment: AnyObject, Sendable {
    /// Battery percent, 0–100. nil when the platform gives none.
    func batteryPercent() -> UInt8?

    /// False while the app is in the background.
    var isAppActive: Bool { get }

    /// Adds an observer. Observers are called on an arbitrary thread, one event at a time,
    /// and live as long as the environment does.
    func addLifecycleObserver(_ observer: @escaping @Sendable (AppLifecycleEvent) -> Void)
}
