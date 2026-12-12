import Foundation
@testable import FriendFinderKit

/// A `LocationSource` that always reports `.always` and, while started, emits a fix at a
/// fixed point once per second with the current time and 5 m accuracy.
final class FixedLocationSource: LocationSource, @unchecked Sendable {
    // @unchecked: mutable state is guarded by `lock`; the timer runs on `queue`.
    private let coordinate: Coordinate
    private let queue = DispatchQueue(label: "ffnode.location")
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

    /// No compass here: the node's point is fixed and it never reports a heading.
    func setHeadingActive(_ active: Bool) {}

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

/// A `GroupStore` in memory, for runs without `--state`.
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

/// A `GroupStore` that keeps `PersistedState` as JSON in one file, readable only by the owner.
/// The file holds the group key and, with `--organizer-code`, the organizer code in plain
/// text: it is a throwaway test file, never commit or share it.
///
/// Each save writes a new file created with mode 0600 (never readable by others, not even
/// for a moment) next to the old one and renames it over it, so a crash leaves either file.
final class JSONFileGroupStore: GroupStore, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
    }

    func load() -> GroupStoreLoad {
        lock.lock()
        defer { lock.unlock() }
        guard FileManager.default.fileExists(atPath: url.path) else { return .empty }
        guard let data = try? Data(contentsOf: url) else {
            Diagnostic.print("state file could not be read; not saving to it")
            return .unavailable
        }
        do {
            return .found(try JSONDecoder().decode(PersistedState.self, from: data))
        } catch {
            Diagnostic.print("state file could not be decoded; starting with no stored state")
            return .empty
        }
    }

    func save(_ state: PersistedState) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let data = try JSONEncoder().encode(state)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try Self.writeOwnerOnly(data, to: url)
        } catch {
            Diagnostic.print("state file could not be written")
        }
    }

    private struct WriteFailed: Error {}

    /// Writes `data` to a temporary file created with mode 0600, then renames it over `url`.
    /// The file mode is set again in case an older file with wider permissions was replaced.
    private static func writeOwnerOnly(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw WriteFailed() }
        var written = 0
        let complete: Bool = data.withUnsafeBytes { buffer in
            while written < buffer.count {
                let result = write(descriptor, buffer.baseAddress! + written, buffer.count - written)
                if result <= 0 { return false }
                written += result
            }
            return true
        }
        let synced = fsync(descriptor) == 0
        close(descriptor)
        guard complete, synced, chmod(temporary.path, 0o600) == 0,
              rename(temporary.path, url.path) == 0 else {
            unlink(temporary.path)
            throw WriteFailed()
        }
    }
}

/// The link layer for `--no-bluetooth`: always ready, never has a link, sends nowhere.
/// The node is then internet-only.
final class NoLinkLayer: LinkLayer, @unchecked Sendable {
    // Stateless: events are never emitted, so the handler is not kept.
    func setEventHandler(_ handler: @escaping @Sendable (LinkEvent) -> Void) {}
    func start() {}
    func stop() {}
    func send(_ frame: Data, to target: LinkTarget) {}
    func links() -> [LinkInfo] { [] }
    var availability: LinkLayerAvailability { .ready }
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
