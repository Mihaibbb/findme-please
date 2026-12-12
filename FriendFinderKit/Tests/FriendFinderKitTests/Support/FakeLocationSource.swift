import Foundation
@testable import FriendFinderKit

/// A `LocationSource` driven by tests. Call `emit(_:)` to push an event to the handler,
/// `setAuthorization(_:)` to change the reported authorization, and read the counters
/// to see which calls were made. Thread-safe.
final class FakeLocationSource: LocationSource, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (LocationEvent) -> Void)?
    private var currentAuthorization: LocationAuthorization
    private var currentLastFix: LocationFix?
    private var requests = 0
    private var starts = 0
    private var stops = 0
    private var headingActiveCalls: [Bool] = []

    init(authorization: LocationAuthorization = .notDetermined) {
        currentAuthorization = authorization
    }

    func setEventHandler(_ handler: @escaping @Sendable (LocationEvent) -> Void) {
        locked { self.handler = handler }
    }

    var authorization: LocationAuthorization { locked { currentAuthorization } }
    var lastFix: LocationFix? { locked { currentLastFix } }
    var requestAuthorizationCount: Int { locked { requests } }
    var startCount: Int { locked { starts } }
    var stopCount: Int { locked { stops } }
    /// Every `setHeadingActive(_:)` argument, in order.
    var headingActiveHistory: [Bool] { locked { headingActiveCalls } }

    func requestAuthorization() { locked { requests += 1 } }
    func start() { locked { starts += 1 } }
    func stop() { locked { stops += 1 } }
    func setHeadingActive(_ active: Bool) { locked { headingActiveCalls.append(active) } }

    /// Changes the reported authorization without emitting an event.
    func setAuthorization(_ value: LocationAuthorization) {
        locked { currentAuthorization = value }
    }

    /// Delivers `event` to the handler. A `.fix` updates `lastFix` and an
    /// `.authorization` updates `authorization`, as the real source does.
    func emit(_ event: LocationEvent) {
        let target: (@Sendable (LocationEvent) -> Void)? = locked {
            switch event {
            case .fix(let fix): currentLastFix = fix
            case .authorization(let value): currentAuthorization = value
            case .heading, .headingUnavailable: break
            }
            return handler
        }
        target?(event)
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
