import Foundation
@testable import FriendFinderKit

// Stand-ins as in Tools/ffnode/Sources/ffnode/StandIns.swift: a Mac has no phone location,
// battery or Keychain group store the engine should use. Copied, not shared, so ffnode
// stays untouched.

/// A `LocationSource` that always reports `.always` and, while started, emits a fix at a
/// fixed point once per second. The Regie pauses position sharing, so the point never leaves
/// the engine; it is a neutral point (0, 0) in any case, never this Mac's real location.
final class FixedLocationSource: LocationSource, @unchecked Sendable {
    // @unchecked: mutable state is guarded by `lock`; the timer runs on `queue`.
    private let coordinate: Coordinate
    private let queue = DispatchQueue(label: "regie.location")
    private let lock = NSLock()
    private var handler: (@Sendable (LocationEvent) -> Void)?
    private var fix: LocationFix?
    private var timer: DispatchSourceTimer?

    init(coordinate: Coordinate) {
        self.coordinate = coordinate
    }

    func setEventHandler(_ handler: @escaping @Sendable (LocationEvent) -> Void) {
        locked { self.handler = handler }
    }

    var authorization: LocationAuthorization { .always }

    var lastFix: LocationFix? { locked { fix } }

    func requestAuthorization() {}

    /// A Mac node never reports a heading, so there is nothing to switch on or off.
    func setHeadingActive(_ active: Bool) {}

    func start() {
        let created: DispatchSourceTimer? = locked {
            guard timer == nil else { return nil }
            let source = DispatchSource.makeTimerSource(queue: queue)
            timer = source
            return source
        }
        guard let created else { return }
        created.schedule(deadline: .now(), repeating: 1.0)
        created.setEventHandler { [weak self] in self?.emitFix() }
        created.resume()
    }

    func stop() {
        let current: DispatchSourceTimer? = locked {
            defer { timer = nil }
            return timer
        }
        current?.cancel()
    }

    private func emitFix() {
        let newFix = LocationFix(coordinate: coordinate, accuracyMeters: 5, timestamp: Date())
        let target: (@Sendable (LocationEvent) -> Void)? = locked {
            fix = newFix
            return handler
        }
        target?(.fix(newFix))
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// A `GroupStore` in memory only. The engine keeps the organizer code in its stored state:
/// here that state never reaches the disk or the Keychain, and is gone when the Regie quits.
final class MemoryGroupStore: GroupStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state: PersistedState?

    func load() -> GroupStoreLoad {
        lock.lock()
        defer { lock.unlock() }
        return state.map(GroupStoreLoad.found) ?? .empty
    }

    func save(_ state: PersistedState) {
        lock.lock()
        self.state = state
        lock.unlock()
    }
}

/// A host that is always in front, on full battery, with protected data always available.
final class StaticAppEnvironment: AppEnvironment, @unchecked Sendable {
    // Immutable; observers are never called, so none are kept.
    func batteryPercent() -> UInt8? { 100 }
    var isAppActive: Bool { true }
    func addLifecycleObserver(_ observer: @escaping @Sendable (AppLifecycleEvent) -> Void) {}
    var isProtectedDataAvailable: Bool { true }
    func addProtectedDataObserver(_ observer: @escaping @Sendable () -> Void) {}
}

/// The link layer of the fake-announcement engine. It has no Bluetooth of its own: it hands
/// the announcement frames that engine sends to the real engine's Bluetooth link layer, which
/// sends them on every open link. Everything else is dropped: the fake engine sends no
/// `hello` (it never sees a link open) and no other frame, and it receives nothing.
///
/// So the real engine keeps running untouched, with one set of Bluetooth managers, and no
/// second GATT service is ever published on this Mac.
final class AnnouncementOnlyLink: LinkLayer, @unchecked Sendable {
    // Immutable: `base` is thread-safe by the `LinkLayer` contract.
    private let base: LinkLayer

    init(base: LinkLayer) {
        self.base = base
    }

    func setEventHandler(_ handler: @escaping @Sendable (LinkEvent) -> Void) {}
    func start() {}
    func stop() {}

    func send(_ frame: Data, to target: LinkTarget) {
        guard let decoded = try? MeshFrame(decoding: frame), decoded.header.type == .announcement else { return }
        base.send(frame, to: .all)
    }

    func links() -> [LinkInfo] { [] }

    var availability: LinkLayerAvailability { base.availability }
}
