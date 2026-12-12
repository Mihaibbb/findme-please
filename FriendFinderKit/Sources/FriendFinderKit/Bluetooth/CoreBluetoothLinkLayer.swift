import Foundation

/// Turns the two Bluetooth roles (central and peripheral) into one `LinkLayer`.
///
/// Threading:
/// - `queue` is the one serial Bluetooth queue, shared with the roles. Every role
///   call and every piece of mutable state marked "Bluetooth queue" lives on it.
/// - `start()` / `stop()` run synchronously on `queue` (inline when already on it),
///   so the roles' managers exist when `start()` returns (state restoration).
/// - `send` only enqueues onto `queue` and returns.
/// - `links()` and `availability` read a lock-protected snapshot that is refreshed
///   on `queue`; they never wait on `queue`.
/// - The event handler is called on `queue`, never while the lock is held. The
///   Bluetooth queue never waits on any other queue.
///
/// Availability: every time the merged availability is recomputed (any role event,
/// the refresh timer, `start()`, `stop()`), `.availabilityChanged` is emitted if the
/// value differs from the last one emitted, so each change is reported exactly once
/// however the roles order their property update, link events and own report.
final class CoreBluetoothLinkLayer: LinkLayer, @unchecked Sendable {
    // @unchecked: `roles` and the "Bluetooth queue" state are touched only on
    // `queue`; the "Snapshot" state only under `lock`.

    static let defaultRefreshInterval: DispatchTimeInterval = .seconds(2)
    private let refreshInterval: DispatchTimeInterval

    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<UInt8>()

    // MARK: Bluetooth queue
    private let roles: [BLERole]
    private var started = false
    /// The links this facade has forwarded `.opened` for, and the index of the role that owns each.
    private var openLinks: [LinkID: Int] = [:]
    /// Links whose dropped `.received` was already logged since they were last open.
    private var loggedDrops: Set<LinkID> = []
    /// The availability last passed to the event handler.
    private var emittedAvailability: LinkLayerAvailability = .unknown
    private var refreshTimer: DispatchSourceTimer?
    private let environment: AppEnvironment

    // MARK: Snapshot (lock)
    private let lock = NSLock()
    private var eventHandler: (@Sendable (LinkEvent) -> Void)?
    private var linkSnapshot: [LinkInfo] = []
    private var availabilitySnapshot: LinkLayerAvailability = .unknown

    /// `roles` are created by the caller on any thread but used only on `queue` from here on.
    /// `refreshInterval` is how often the roles are re-read while started.
    init(
        roles: [BLERole],
        queue: DispatchQueue,
        environment: AppEnvironment,
        refreshInterval: DispatchTimeInterval = CoreBluetoothLinkLayer.defaultRefreshInterval
    ) {
        self.roles = roles
        self.queue = queue
        self.environment = environment
        self.refreshInterval = refreshInterval
        queue.setSpecific(key: queueKey, value: 1)

        onQueue {
            for index in roles.indices {
                roles[index].onEvent = { [weak self] event in
                    self?.handle(event, fromRoleAt: index)
                }
            }
            // No handler can be set yet: only the snapshot is filled. The first
            // recomputation after this reports the value if it is not `.unknown`.
            refreshSnapshot(emitAvailabilityChange: false)
        }

        environment.addLifecycleObserver { [weak self] event in
            guard let self else { return }
            self.queue.async { self.forward(event) }
        }
    }

    deinit {
        refreshTimer?.cancel()
    }

    // MARK: - LinkLayer (any queue)

    func setEventHandler(_ handler: @escaping @Sendable (LinkEvent) -> Void) {
        lock.lock()
        eventHandler = handler
        lock.unlock()
    }

    func start() {
        onQueue {
            guard !started else { return }
            started = true
            Log.bluetooth.info("Link layer starting \(self.roles.count, privacy: .public) roles")
            // Roles assume the app is in front. After a background relaunch by iOS
            // (state restoration) that is false, and no lifecycle event will say so.
            let startsInBackground = !environment.isAppActive
            for role in roles {
                role.start()
                if startsInBackground {
                    role.appDidEnterBackground()
                }
            }
            refreshSnapshot()
            startRefreshTimer()
        }
    }

    func stop() {
        onQueue {
            guard started else { return }
            started = false
            Log.bluetooth.info("Link layer stopping")
            refreshTimer?.cancel()
            refreshTimer = nil
            for role in roles {
                role.stop()
            }
            if !openLinks.isEmpty {
                // Roles promise a `.closed` for each link on stop; nothing is synthesized.
                Log.bluetooth.error("\(self.openLinks.count, privacy: .public) links still open after stop")
            }
            refreshSnapshot()
        }
    }

    func send(_ frame: Data, to target: LinkTarget) {
        queue.async { [self] in
            let targets = openLinks
                .filter { target.includes($0.key) }
                .sorted { $0.key.rawValue < $1.key.rawValue }
            for (link, roleIndex) in targets {
                if !roles[roleIndex].send(frame, to: link) {
                    Log.bluetooth.debug("Role refused a \(frame.count, privacy: .public)-byte frame for \(link.rawValue)")
                }
            }
            if !targets.isEmpty {
                noteTrafficOnEveryRole()
            }
        }
    }

    func links() -> [LinkInfo] {
        lock.lock()
        defer { lock.unlock() }
        return linkSnapshot
    }

    func setSignalPriority(_ links: Set<LinkID>) {
        queue.async { [self] in
            for role in roles {
                role.setSignalPriority(links)
            }
        }
    }

    var availability: LinkLayerAvailability {
        lock.lock()
        defer { lock.unlock() }
        return availabilitySnapshot
    }

    // MARK: - Availability merge

    static func merge(_ values: [LinkLayerAvailability]) -> LinkLayerAvailability {
        if values.contains(.unauthorized) { return .unauthorized }
        if values.contains(.unsupported) { return .unsupported }
        if values.contains(.poweredOff) { return .poweredOff }
        if !values.isEmpty, values.allSatisfy({ $0 == .ready }) { return .ready }
        return .unknown
    }

    // MARK: - Bluetooth queue

    private func onQueue(_ body: () -> Void) {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            body()
        } else {
            queue.sync(execute: body)
        }
    }

    private func handle(_ event: BLERoleEvent, fromRoleAt index: Int) {
        switch event {
        case .opened(let link):
            openLinks[link] = index
            loggedDrops.remove(link)
            refreshSnapshot()
            emit(.opened(link))

        case .closed(let link):
            openLinks[link] = nil
            refreshSnapshot()
            emit(.closed(link))

        case .received(let frame, let link):
            guard openLinks[link] != nil else {
                if loggedDrops.insert(link).inserted {
                    Log.bluetooth.error("Dropped a frame from \(link.rawValue), which is not open")
                }
                return
            }
            emit(.received(frame, from: link))
            noteTrafficOnEveryRole()

        case .signal(let link, let rssi, let at):
            guard openLinks[link] != nil else { return }
            refreshSnapshot()
            emit(.signal(link, rssi: rssi, at: at))

        case .availabilityChanged(let value):
            refreshSnapshot(override: (index, value))
        }
    }

    /// Traffic on one link counts for every role: frames from a neighbour
    /// usually arrive on the peripheral role (neighbours send on their
    /// central link), yet the central role's scan duty cycle and both roles'
    /// background catch-up maintenance depend on it.
    private func noteTrafficOnEveryRole() {
        for role in roles {
            role.noteTraffic()
        }
    }

    private func forward(_ event: AppLifecycleEvent) {
        for role in roles {
            switch event {
            case .didEnterBackground: role.appDidEnterBackground()
            case .didBecomeActive: role.appDidBecomeActive()
            }
        }
    }

    /// Re-reads the roles into the snapshot, then emits `.availabilityChanged` when the
    /// merged value differs from the last one emitted (unless `emitAvailabilityChange`
    /// is false, which only `init` uses). The snapshot is stored first, so the handler
    /// sees it, and the availability event goes out before the link event that caused
    /// the recomputation. `override` is the availability a role just reported, used
    /// instead of its property in case the role updates that afterwards.
    private func refreshSnapshot(
        emitAvailabilityChange: Bool = true,
        override: (index: Int, value: LinkLayerAvailability)? = nil
    ) {
        var infos: [LinkID: LinkInfo] = [:]
        for role in roles {
            for info in role.linkInfos() where openLinks[info.id] != nil {
                infos[info.id] = info
            }
        }
        // A link the facade reported open stays listed even if its role omits it.
        for (link, index) in openLinks where infos[link] == nil {
            infos[link] = LinkInfo(id: link, role: roles[index].role, rssi: nil, writeLimit: nil)
        }
        let snapshot = infos.values.sorted { $0.id.rawValue < $1.id.rawValue }

        let values = roles.indices.map { index in
            override?.index == index ? override!.value : roles[index].availability
        }
        let merged = Self.merge(values)

        lock.lock()
        linkSnapshot = snapshot
        availabilitySnapshot = merged
        lock.unlock()

        if emitAvailabilityChange, merged != emittedAvailability {
            emittedAvailability = merged
            Log.bluetooth.info("Availability \(String(describing: merged), privacy: .public)")
            emit(.availabilityChanged(merged))
        }
    }

    private func startRefreshTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + refreshInterval, repeating: refreshInterval)
        timer.setEventHandler { [weak self] in
            self?.refreshSnapshot()
        }
        timer.resume()
        refreshTimer = timer
    }

    private func emit(_ event: LinkEvent) {
        lock.lock()
        let handler = eventHandler
        lock.unlock()
        handler?(event)
    }
}
