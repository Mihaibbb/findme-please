// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEService.swift @ 669d5ea
// (manager creation, lines 519-553), bitchat/Services/BLE/BLEService+LinkEventsAndReception.swift
// (writeOrEnqueue / drainPendingWrites / app lifecycle, lines 323-478),
// bitchat/Services/BLE/BLEService+Maintenance.swift and
// bitchat/Services/BLE/BLEService+TransportConformance.swift (maintenance cadence).
//
// The central half of Bitchat's `BLEService`, as its own object. No announces,
// peer IDs, Noise, fragmentation or redundant-link policy: a link is
// `c:<peripheral identifier>` and is open once notify is confirmed.
@preconcurrency import CoreBluetooth
import Foundation

/// Pure maintenance decisions (Bitchat: `BLEMaintenancePolicy` and the cadence
/// rules in `BLEService+TransportConformance.swift`).
enum BLECentralMaintenancePolicy {
    static func interval(isIdle: Bool, lowPowerMode: Bool) -> TimeInterval {
        guard isIdle else { return BLEConfig.bleCentralMaintenanceInterval }
        return lowPowerMode
            ? BLEConfig.bleCentralMaintenanceIdleIntervalLowPower
            : BLEConfig.bleCentralMaintenanceIdleInterval
    }

    /// True only when no physical links, queued candidates or pending writes remain.
    static func isIdle(hasActiveLinks: Bool, candidateCount: Int, hasPendingWrites: Bool) -> Bool {
        !hasActiveLinks && candidateCount == 0 && !hasPendingWrites
    }

    static func shouldRunCleanup(cycle: Int) -> Bool {
        cycle.isMultiple(of: BLEConfig.bleCentralMaintenanceCleanupEveryCycles)
    }

    /// Bitchat resets its cycle counter at 6 to prevent overflow.
    static func shouldResetCounter(cycle: Int) -> Bool {
        cycle >= 2 * BLEConfig.bleCentralMaintenanceCleanupEveryCycles
    }

    /// The maintenance timer is suspended with the app, so a frame arriving while
    /// backgrounded means the radio woke us: run the pass the timer would have run,
    /// at most once per normal interval.
    static func shouldRunBackgroundWakeMaintenance(
        appIsActive: Bool,
        lastMaintenanceAt: Date,
        now: Date,
        interval: TimeInterval = BLEConfig.bleCentralMaintenanceInterval
    ) -> Bool {
        !appIsActive && now.timeIntervalSince(lastMaintenanceAt) >= interval
    }
}

/// This phone as BLE central: scans for our service, connects, discovers,
/// subscribes, writes frames without response and receives them as notifications.
final class BLECentralRole: NSObject, BLERole, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    let role: LinkRole = .central
    var onEvent: ((BLERoleEvent) -> Void)?

    private(set) var availability: LinkLayerAvailability = .unknown

    let queue: DispatchQueue
    let scheduler: BLEEngineScheduling
    let linkStateStore = BLECentralLinkStateStore()
    let radio: BLERadioController
    let logRateLimiter = BLELogRateLimiter(defaultMinimumInterval: BLEConfig.bleCentralLogRateLimitSeconds)

    var centralManager: CBCentralManager?
    var pendingPeripheralWrites = BLEOutboundWriteBuffer()

    /// Between `start()` and `stop()`. Plays the part of Bitchat's panic latch:
    /// delegate callbacks that would open links are ignored while false.
    private(set) var isRunning = false
    /// Assumed active until told otherwise, as in Bitchat. A relaunch into the
    /// background must be reported with `appDidEnterBackground()`.
    private(set) var isAppActive = true

    // Maintenance
    private var maintenanceWorkItem: DispatchWorkItem?
    private var maintenanceIntervalSeconds: TimeInterval?
    private var maintenanceCounter = 0
    var lastMaintenanceAt: Date = .distantPast

    init(queue: DispatchQueue, scheduler: BLEEngineScheduling? = nil) {
        self.queue = queue
        let scheduler = scheduler ?? BLEEngineDispatchScheduler()
        scheduler.activate(engineQueue: queue)
        self.scheduler = scheduler
        self.radio = BLERadioController(scheduler: scheduler, linkStateStore: linkStateStore)
        super.init()
        linkStateStore.assumeOwnership(of: queue)
        radio.delegate = self
        radio.peripheralDelegate = self
    }

    deinit {
        maintenanceWorkItem?.cancel()
    }

    @inline(__always)
    func assertOnQueue() {
        #if DEBUG
        dispatchPrecondition(condition: .onQueue(queue))
        #endif
    }

    // MARK: - BLERole

    func start() {
        assertOnQueue()
        isRunning = true
        initializeCentralManagerIfNeeded()
        startMaintenanceIfNeeded()
        // Route scanning through the radio so scan options stay consistent.
        // Does nothing until poweredOn; centralManagerDidUpdateState starts it then.
        radio.startScanning()
    }

    func stop() {
        assertOnQueue()
        guard isRunning else { return }
        isRunning = false
        stopMaintenance()
        radio.stopScanning()
        radio.reset()

        let states = linkStateStore.peripheralStates
        if centralManager?.state == .poweredOn {
            for state in states {
                centralManager?.cancelPeripheralConnection(state.peripheral)
            }
        }
        pendingPeripheralWrites.removeAll()
        linkStateStore.clearPeripherals()
        for state in states where state.isOpen {
            emit(.closed(BLECentralLinkIDs.linkID(forPeripheralID: state.peripheral.identifier.uuidString)))
        }
        Log.bluetooth.info("central stopped; closed \(states.filter(\.isOpen).count, privacy: .public) link(s)")
    }

    @discardableResult
    func send(_ frame: Data, to link: LinkID) -> Bool {
        assertOnQueue()
        guard isRunning,
              let peripheralID = BLECentralLinkIDs.peripheralID(for: link),
              let state = linkStateStore.state(forPeripheralID: peripheralID),
              state.isOpen,
              let characteristic = state.characteristic else {
            if logRateLimiter.shouldLog(key: "send-not-open:\(link.rawValue)") {
                Log.bluetooth.warning("dropping frame for link that is not open link=\(link.rawValue, privacy: .public) bytes=\(frame.count, privacy: .public)")
            }
            return false
        }
        guard !frame.isEmpty else { return false }

        let peripheral = state.peripheral
        let writeLimit = peripheral.maximumWriteValueLength(for: .withoutResponse)
        guard frame.count <= writeLimit else {
            Log.bluetooth.error("dropping frame above write limit link=\(link.rawValue, privacy: .public) bytes=\(frame.count, privacy: .public) limit=\(writeLimit, privacy: .public)")
            return false
        }

        if peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(frame, for: characteristic, type: .withoutResponse)
            return true
        }

        let attempt = pendingPeripheralWrites.enqueueReportingAcceptance(
            data: frame,
            for: peripheralID,
            priority: .high,
            capBytes: BLEConfig.bleCentralPendingWriteBufferCapBytes
        )
        switch attempt.result {
        case .oversized(let bytes):
            Log.bluetooth.warning("rejecting oversized write (\(bytes, privacy: .public)B) link=\(link.rawValue, privacy: .public)")
        case let .enqueued(trimmedBytes, remainingBytes) where trimmedBytes > 0:
            Log.bluetooth.warning("trimmed pending writes by \(trimmedBytes, privacy: .public)B to \(remainingBytes, privacy: .public)B link=\(link.rawValue, privacy: .public)")
        case .enqueued:
            break
        }
        return attempt.accepted
    }

    func linkInfos() -> [LinkInfo] {
        assertOnQueue()
        return linkStateStore.peripheralStates
            .filter(\.isOpen)
            .map { state in
                LinkInfo(
                    id: BLECentralLinkIDs.linkID(forPeripheralID: state.peripheral.identifier.uuidString),
                    role: .central,
                    rssi: state.rssi,
                    writeLimit: state.peripheral.maximumWriteValueLength(for: .withoutResponse)
                )
            }
            .sorted { $0.id.rawValue < $1.id.rawValue }
    }

    func appDidEnterBackground() {
        assertOnQueue()
        isAppActive = false
        guard isRunning else { return }
        // Stop foreground duty-cycle timer; background scanning uses OS coalescing.
        radio.stopDutyCycle()
        radio.restartScanning()
        updateMaintenanceCadence(isIdle: isCompletelyIdle)
        #if os(iOS)
        radio.armPendingBackgroundConnects()
        #endif
    }

    func appDidBecomeActive() {
        assertOnQueue()
        isAppActive = true
        guard isRunning else { return }
        radio.restartScanning()
        #if os(iOS)
        radio.cancelStalePendingConnects()
        #endif
        updateMaintenanceCadence(isIdle: false)
    }

    // MARK: - Manager

    private func initializeCentralManagerIfNeeded() {
        guard centralManager == nil else { return }
        // On iOS the restoration identifier lets the system relaunch us for a
        // pending connect or a scan match after termination.
        #if os(iOS)
        let options: [String: Any] = [
            CBCentralManagerOptionRestoreIdentifierKey: BLEIdentifiers.centralRestoreIdentifier
        ]
        centralManager = CBCentralManager(delegate: self, queue: queue, options: options)
        #else
        centralManager = CBCentralManager(delegate: self, queue: queue)
        #endif
        radio.central = centralManager
    }

    // MARK: - Events

    func emit(_ event: BLERoleEvent) {
        onEvent?(event)
    }

    func updateAvailability(_ newValue: LinkLayerAvailability) {
        guard newValue != availability else { return }
        availability = newValue
        emit(.availabilityChanged(newValue))
    }

    // MARK: - Writes

    func drainPendingWrites(for peripheral: CBPeripheral) {
        guard isRunning else { return }
        let uuid = peripheral.identifier.uuidString
        guard let state = linkStateStore.state(forPeripheralID: uuid),
              state.isOpen,
              let characteristic = state.characteristic else { return }

        pendingPeripheralWrites.drain(for: uuid) { item in
            guard peripheral.canSendWriteWithoutResponse else { return false }
            peripheral.writeValue(item.data, for: characteristic, type: .withoutResponse)
            return true
        }
    }

    /// Periodically try to drain pending writes as a backup in case
    /// `peripheralIsReady(toSendWriteWithoutResponse:)` is missed or delayed.
    func drainAllPendingWrites() {
        guard !pendingPeripheralWrites.isEmpty else { return }
        for uuid in pendingPeripheralWrites.peripheralIDs {
            guard let state = linkStateStore.state(forPeripheralID: uuid), state.isOpen else { continue }
            drainPendingWrites(for: state.peripheral)
        }
    }

    /// Physical half of a link teardown: its write backpressure and link-state
    /// entry. Emits `.closed` if the link was open.
    func discardPeripheralLinkPhysical(_ peripheralID: String) {
        pendingPeripheralWrites.discardAll(for: peripheralID)
        if let removed = linkStateStore.removePeripheral(peripheralID), removed.isOpen {
            emit(.closed(BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)))
        }
    }

    // MARK: - Maintenance

    var isCompletelyIdle: Bool {
        BLECentralMaintenancePolicy.isIdle(
            hasActiveLinks: linkStateStore.hasActiveLinks,
            candidateCount: radio.candidateCount,
            hasPendingWrites: !pendingPeripheralWrites.isEmpty
        )
    }

    private func startMaintenanceIfNeeded() {
        guard maintenanceIntervalSeconds == nil else { return }
        maintenanceIntervalSeconds = BLEConfig.bleCentralMaintenanceInterval
        scheduleMaintenanceTick()
    }

    private func stopMaintenance() {
        maintenanceWorkItem?.cancel()
        maintenanceWorkItem = nil
        maintenanceIntervalSeconds = nil
    }

    private func scheduleMaintenanceTick() {
        maintenanceWorkItem?.cancel()
        guard let interval = maintenanceIntervalSeconds else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning, self.maintenanceIntervalSeconds != nil else { return }
            self.performMaintenance()
            self.scheduleMaintenanceTick()
        }
        maintenanceWorkItem = work
        scheduler.schedule(after: interval, execute: work)
    }

    /// Stretches the maintenance cadence when completely idle and snaps back to
    /// the active cadence as soon as links, candidates or pending writes return.
    func updateMaintenanceCadence(isIdle: Bool) {
        guard let current = maintenanceIntervalSeconds else { return }
        let target = BLECentralMaintenancePolicy.interval(
            isIdle: isIdle,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
        guard target != current else { return }
        maintenanceIntervalSeconds = target
        scheduleMaintenanceTick()
    }

    /// Snaps maintenance cadence back to active when a link comes online.
    func wakeMaintenanceCadenceIfNeeded() {
        updateMaintenanceCadence(isIdle: false)
    }

    func performMaintenance() {
        guard isRunning else { return }
        maintenanceCounter += 1
        let now = Date()
        lastMaintenanceAt = now

        let openCount = linkStateStore.openLinkCount

        // Update scanning duty-cycle based on connectivity
        radio.updateScanningDutyCycle(connectedCount: openCount)
        radio.updateRSSIThreshold(connectedCount: openCount)

        // Drain the connection candidate queue only when candidates exist.
        if radio.candidateCount > 0 {
            radio.tryConnectFromQueue()
        }

        // Clean old connection timeout backoff entries (> window)
        if BLECentralMaintenancePolicy.shouldRunCleanup(cycle: maintenanceCounter) {
            radio.pruneConnectionTimeouts(
                before: now.addingTimeInterval(-BLEConfig.bleConnectTimeoutBackoffWindowSeconds)
            )
        }

        drainAllPendingWrites()

        updateMaintenanceCadence(isIdle: isCompletelyIdle)

        if BLECentralMaintenancePolicy.shouldResetCounter(cycle: maintenanceCounter) {
            maintenanceCounter = 0
        }
    }

    /// Catch-up maintenance for background wake windows. Rate-limited to the
    /// normal maintenance cadence so a burst of inbound frames during one wake
    /// still runs at most one extra pass.
    func performBackgroundWakeMaintenanceIfStale() {
        guard isRunning,
              BLECentralMaintenancePolicy.shouldRunBackgroundWakeMaintenance(
                appIsActive: isAppActive,
                lastMaintenanceAt: lastMaintenanceAt,
                now: Date()
              ) else { return }
        performMaintenance()
    }
}

// MARK: - BLERadioControllerDelegate

extension BLECentralRole: BLERadioControllerDelegate {
    func radioIsRunning() -> Bool { isRunning }

    func radioIsAppActive() -> Bool { isAppActive }

    func radioTearDownPeripheralLink(_ peripheralID: String) {
        discardPeripheralLinkPhysical(peripheralID)
    }

    func radioDidQueueConnectionCandidate() {
        wakeMaintenanceCadenceIfNeeded()
    }
}
