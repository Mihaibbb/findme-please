// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLERadioController.swift @ 669d5ea
//
// Changes from Bitchat:
// - Central role only: advertising payload, fragment-train scan pauses and the
//   panic latch are gone (a stopped role plays the panic latch's part).
// - Every delay (scan duty cycle, connect timeout, queue retry) runs through an
//   injected `BLEEngineScheduling` instead of `DispatchSourceTimer`/`asyncAfter`.
//   The duty cycle is a chain of one-shot work items with the same on/off timing.
// - `armPendingBackgroundConnects` and `cancelStalePendingConnects` run inline:
//   callers are already on the Bluetooth queue (Bitchat hopped from main).
// - Decisions that need no live `CBCentralManager` are static functions.
// - Discovery also refreshes the RSSI kept for an existing link.
// - The connect-timeout check is tied to its own attempt, so a timer from an
//   earlier attempt cannot cancel a later one.
// - Low Power Mode duty-cycles the scan only while a link is open (Bitchat:
//   also with no link, so an isolated phone scanned 3 s out of every 18 s).
// - The recent-peripheral cache can be emptied (after a stack reset).
@preconcurrency import CoreBluetooth
import Foundation

/// The radio's contact points back into the central role. All calls arrive on
/// the Bluetooth queue.
protocol BLERadioControllerDelegate: AnyObject {
    /// False once the role is stopped (Bitchat: `radioIsPanicSuspended`, inverted).
    func radioIsRunning() -> Bool
    /// App-active snapshot (drives allow-duplicates scanning and background
    /// connect deferral).
    func radioIsAppActive() -> Bool
    /// A connect attempt died (timeout or foreground stale-reclaim): retire the
    /// link's bookkeeping - write buffer and the link-state entry itself.
    func radioTearDownPeripheralLink(_ peripheralID: String)
    /// A discovery entered the connection candidate queue; wake maintenance from
    /// idle cadence so the first weak peer is drained promptly.
    func radioDidQueueConnectionCandidate()
}

enum BLEConnectTimeoutDecision: Equatable {
    /// The attempt already finished (connected, failed or torn down).
    case none
    /// CoreBluetooth reports connected although `didConnect` has not run yet.
    case alreadyConnected
    /// Backgrounded: leave the connect pending for wake-on-proximity.
    case deferWhileBackgrounded
    case cancel
}

/// Bluetooth-queue-confined owner of the central-role radio policy: discovery
/// admission, the connection budget and queue, connect timeouts,
/// wake-on-proximity background connects, scan duty-cycling and RSSI adaptation.
final class BLERadioController: @unchecked Sendable {
    weak var delegate: BLERadioControllerDelegate?
    /// The role is every peripheral's CBPeripheralDelegate; connects initiated
    /// here must point new peripherals at it.
    weak var peripheralDelegate: CBPeripheralDelegate?
    /// Attached when the role creates its manager.
    weak var central: CBCentralManager?

    private let scheduler: BLEEngineScheduling
    private let linkStateStore: BLECentralLinkStateStore

    // Connection budget & scheduling (central role)
    private var connectionScheduler = BLEConnectionScheduler<CBPeripheral>()
    // Recently seen peripherals retained for background wake-on-proximity connects
    private let recentPeripheralCache = BLERecentPeripheralCache<CBPeripheral>()

    // Adaptive scanning duty-cycle
    private var dutyCycleRunning = false
    private var dutyWorkItem: DispatchWorkItem?
    private var dutyOnDuration: TimeInterval = BLEConfig.bleDutyOnDuration
    private var dutyOffDuration: TimeInterval = BLEConfig.bleDutyOffDuration
    private var dutyActive: Bool = false
    private var lastScanAllowDuplicates: Bool?
    private var lastTrafficAt: Date?
    #if os(iOS)
    // Stale restored pending connects explicitly cancelled on foreground return;
    // CoreBluetooth still delivers `didFailToConnect` ("Device is invalid") for
    // each one, so track them briefly to avoid false failure penalties/error logs.
    private var expectedCancelledConnects: [String: Date] = [:]
    #endif

    init(
        scheduler: BLEEngineScheduling,
        linkStateStore: BLECentralLinkStateStore
    ) {
        self.scheduler = scheduler
        self.linkStateStore = linkStateStore
    }

    deinit {
        dutyWorkItem?.cancel()
    }

    private var isRunning: Bool { delegate?.radioIsRunning() == true }
    private var isAppActive: Bool { delegate?.radioIsAppActive() ?? true }

    // MARK: - Scanning

    /// Allow duplicates while active and below the central link budget for fast
    /// discovery. Under Low Power Mode, in background, or once all central link
    /// slots are saturated, coalesced CoreBluetooth discoveries avoid waking the
    /// CPU on every nearby BLE advertising beacon.
    static func scanAllowsDuplicates(
        appIsActive: Bool,
        lowPowerMode: Bool,
        connectedOrConnectingCount: Int,
        maxCentralLinks: Int = BLEConfig.bleMaxCentralLinks
    ) -> Bool {
        let isSaturated = connectedOrConnectingCount >= maxCentralLinks
        return appIsActive && !lowPowerMode && !isSaturated
    }

    private var desiredAllowDuplicates: Bool {
        Self.scanAllowsDuplicates(
            appIsActive: isAppActive,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            connectedOrConnectingCount: linkStateStore.connectedOrConnectingPeripheralCount
        )
    }

    func startScanning() {
        guard isRunning,
              let central,
              central.state == .poweredOn,
              !central.isScanning else { return }

        let allowDuplicates = desiredAllowDuplicates
        lastScanAllowDuplicates = allowDuplicates
        central.scanForPeripherals(
            withServices: [BLEIdentifiers.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: allowDuplicates]
        )
    }

    /// Stops any active scan and restarts it with current options.
    func restartScanning() {
        guard isRunning,
              let central,
              central.state == .poweredOn else { return }
        if central.isScanning {
            central.stopScan()
        }
        lastScanAllowDuplicates = nil
        startScanning()
    }

    func stopScanning() {
        stopDutyCycle()
        lastScanAllowDuplicates = nil
        guard let central, central.state == .poweredOn, central.isScanning else { return }
        central.stopScan()
    }

    /// Ensures scanning is active with up-to-date options (e.g. if Low Power
    /// Mode toggled while a scan was already running).
    private func ensureScanningWithCurrentOptions() {
        guard isRunning,
              let central,
              central.state == .poweredOn else { return }
        let desired = desiredAllowDuplicates
        if central.isScanning {
            guard lastScanAllowDuplicates != desired else { return }
            central.stopScan()
            lastScanAllowDuplicates = nil
        }
        startScanning()
    }

    /// A frame was received or sent on any link of either role; keeps
    /// scanning continuous for a while. (Bitchat: inbound packets only.)
    func noteTraffic(at date: Date) {
        lastTrafficAt = date
    }

    func updateScanningDutyCycle(connectedCount: Int) {
        guard let central, central.state == .poweredOn else { return }
        // Duty cycle only when the app is active and at least one peer is
        // connected (or in Low Power Mode); force full-time scanning during
        // active traffic bursts.
        let now = Date()
        let hasRecentTraffic = lastTrafficAt.map {
            now.timeIntervalSince($0) <= BLEConfig.bleRecentTrafficForceScanSeconds
        } ?? false
        let scanPlan = BLEScanDutyPolicy.plan(
            appIsActive: isAppActive,
            connectedCount: connectedCount,
            hasRecentTraffic: hasRecentTraffic,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled
        )

        switch scanPlan {
        case .dutyCycle(let onDuration, let offDuration):
            let durationsChanged = dutyOnDuration != onDuration || dutyOffDuration != offDuration
            dutyOnDuration = onDuration
            dutyOffDuration = offDuration

            if !dutyCycleRunning {
                // Start with scanning ON; turn OFF after onDuration.
                dutyCycleRunning = true
                ensureScanningWithCurrentOptions()
                dutyActive = true
                scheduleDutyOff()
            } else if durationsChanged {
                scheduleDutyOff()
                ensureScanningWithCurrentOptions()
                dutyActive = true
            } else if dutyActive {
                ensureScanningWithCurrentOptions()
            }
        case .continuous:
            // Cancel duty cycle and ensure scanning is ON with current options.
            stopDutyCycle()
            ensureScanningWithCurrentOptions()
        }
    }

    private func scheduleDutyOff() {
        dutyWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.dutyOffFired() }
        dutyWorkItem = work
        scheduler.schedule(after: dutyOnDuration, execute: work)
    }

    private func dutyOffFired() {
        guard dutyCycleRunning, dutyActive, let central else { return }
        if central.state == .poweredOn, central.isScanning {
            central.stopScan()
            lastScanAllowDuplicates = nil
        }
        dutyActive = false
        let resume = DispatchWorkItem { [weak self] in self?.dutyResumeFired() }
        dutyWorkItem = resume
        scheduler.schedule(after: dutyOffDuration, execute: resume)
    }

    private func dutyResumeFired() {
        guard dutyCycleRunning, isRunning else { return }
        if central?.state == .poweredOn { startScanning() }
        dutyActive = true
        scheduleDutyOff()
    }

    /// Restarts scanning after a link was lost and re-plans the duty cycle
    /// with the links left. When `BLEScanDutyPolicy` says so, a running duty
    /// cycle is stopped first, so the re-plan opens a fresh scan-on window
    /// instead of keeping the pending "off" while the lost peer is looked for.
    func restartScanningAfterLinkLoss(connectedCount: Int) {
        if BLEScanDutyPolicy.restartsOnWindowAfterLinkLoss(
            appIsActive: isAppActive,
            dutyCycleRunning: dutyCycleRunning
        ) {
            stopDutyCycle()
        }
        startScanning()
        updateScanningDutyCycle(connectedCount: connectedCount)
    }

    /// True while the foreground scan duty cycle is running.
    var isDutyCycling: Bool { dutyCycleRunning }

    func stopDutyCycle() {
        dutyWorkItem?.cancel()
        dutyWorkItem = nil
        dutyCycleRunning = false
        dutyActive = false
    }

    func updateRSSIThreshold(connectedCount: Int) {
        connectionScheduler.updateRSSIThreshold(
            connectedCount: connectedCount,
            connectedOrConnectingLinkCount: linkStateStore.connectedOrConnectingPeripheralCount,
            now: Date()
        )
    }

    // MARK: - Discovery & connection budget

    func handleDiscovery(
        _ peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi: NSNumber
    ) {
        guard isRunning, let central else { return }
        let peripheralID = peripheral.identifier.uuidString
        let isConnectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true
        let rssiValue = rssi.intValue

        // 127 is CoreBluetooth's "RSSI not available".
        if rssiValue != 127 {
            linkStateStore.updateRSSI(rssiValue, forPeripheralID: peripheralID)
        }

        let candidate = BLEConnectionCandidate(
            peripheral: peripheral,
            peripheralID: peripheralID,
            rssi: rssiValue,
            name: String(peripheralID.prefix(8)),
            isConnectable: isConnectable,
            discoveredAt: Date()
        )
        if isConnectable {
            recentPeripheralCache.record(peripheral, peripheralID: peripheralID, at: candidate.discoveredAt)
        }
        let existingState = linkStateStore.state(forPeripheralID: peripheralID).map(BLEExistingConnectionState.init)

        switch connectionScheduler.handleDiscovery(
            candidate,
            connectedOrConnectingCount: linkStateStore.connectedOrConnectingPeripheralCount,
            existingState: existingState,
            peripheralState: peripheral.state.connectionSchedulerState,
            now: candidate.discoveredAt
        ) {
        case .ignore:
            return
        case .queued:
            delegate?.radioDidQueueConnectionCandidate()
            return
        case .scheduleRetry(let delay):
            scheduler.schedule(after: delay) { [weak self] in
                self?.tryConnectFromQueue()
            }
            return
        case .cancelStaleConnection:
            central.cancelPeripheralConnection(peripheral)
            return
        case .connectNow:
            beginCentralConnection(candidate, using: central, logPrefix: "connect")
        }
    }

    func tryConnectFromQueue() {
        guard isRunning,
              let central,
              central.state == .poweredOn else { return }

        let decision = connectionScheduler.nextCandidate(
            connectedOrConnectingCount: linkStateStore.connectedOrConnectingPeripheralCount,
            isAlreadyConnectingOrConnected: { [linkStateStore] peripheralID in
                let state = linkStateStore.state(forPeripheralID: peripheralID)
                return state?.isConnected == true || state?.isConnecting == true
            },
            now: Date()
        )

        switch decision {
        case .none:
            return
        case .retryAfter(let delay):
            scheduler.schedule(after: delay) { [weak self] in self?.tryConnectFromQueue() }
        case .connect(let candidate):
            beginCentralConnection(candidate, using: central, logPrefix: "queue connect")
        }
    }

    /// `isSameAttempt`: the entry still belongs to the attempt that scheduled
    /// this timeout (its `lastConnectionAttempt` is that attempt's start).
    /// Bitchat checked only "still connecting", so attempt 1's timer could
    /// cancel attempt 2 early and record a false timeout.
    static func connectTimeoutDecision(
        isSameAttempt: Bool,
        isConnecting: Bool,
        isConnected: Bool,
        peripheralIsConnected: Bool,
        appIsActive: Bool
    ) -> BLEConnectTimeoutDecision {
        guard isSameAttempt, isConnecting && !isConnected else { return .none }
        guard !peripheralIsConnected else { return .alreadyConnected }
        guard appIsActive else { return .deferWhileBackgrounded }
        return .cancel
    }

    private func beginCentralConnection(
        _ candidate: BLEConnectionCandidate<CBPeripheral>,
        using central: CBCentralManager,
        logPrefix: String
    ) {
        guard isRunning else { return }
        let peripheral = candidate.peripheral
        let peripheralID = candidate.peripheralID
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)
        let attemptStartedAt = Date()
        linkStateStore.beginConnecting(
            to: peripheral,
            rssi: candidate.rssi == 127 ? nil : candidate.rssi,
            at: attemptStartedAt
        )
        peripheral.delegate = peripheralDelegate
        // No CBConnectPeripheralOptionNotifyOn* keys. Those options are what
        // makes iOS raise the lock-screen "accessory would like to open
        // <app>" prompt, and accepting it names the app.
        central.connect(peripheral, options: nil)
        connectionScheduler.recordConnectionAttempt(at: Date())
        Log.bluetooth.debug("\(logPrefix, privacy: .public) link=\(link.rawValue, privacy: .public) rssi=\(candidate.rssi, privacy: .public)")

        scheduler.schedule(after: BLEConfig.bleConnectTimeoutSeconds) { [weak self] in
            guard let self else { return }
            let state = self.linkStateStore.state(forPeripheralID: peripheralID)
            let decision = Self.connectTimeoutDecision(
                isSameAttempt: state?.lastConnectionAttempt == attemptStartedAt,
                isConnecting: state?.isConnecting ?? false,
                isConnected: state?.isConnected ?? false,
                peripheralIsConnected: peripheral.state == .connected,
                appIsActive: self.isAppActive
            )
            switch decision {
            case .none:
                return
            case .alreadyConnected:
                Log.bluetooth.debug("connect timeout fired but already connected link=\(link.rawValue, privacy: .public)")
            case .deferWhileBackgrounded:
                // Backgrounded: leave the connect pending. iOS never expires
                // it - the controller completes it whenever the peer comes
                // back into range, waking the app (state restoration
                // relaunches us if we were terminated). Foreground return
                // cancels stale pendings via cancelStalePendingConnects().
                Log.bluetooth.info("connect timeout deferred while backgrounded, left pending for wake-on-proximity link=\(link.rawValue, privacy: .public)")
            case .cancel:
                Log.bluetooth.debug("connect timeout link=\(link.rawValue, privacy: .public)")
                central.cancelPeripheralConnection(peripheral)
                self.delegate?.radioTearDownPeripheralLink(peripheralID)
                self.connectionScheduler.recordConnectionTimeout(peripheralID: peripheralID, at: Date())
                self.tryConnectFromQueue()
            }
        }
    }

    // MARK: - Scheduler bookkeeping (called from the role's delegates)

    var candidateCount: Int { connectionScheduler.candidateCount }

    func recordConnectionSuccess(peripheralID: String) {
        connectionScheduler.recordConnectionSuccess(peripheralID: peripheralID)
    }

    func recordConnectionFailure(peripheralID: String) {
        connectionScheduler.recordConnectionFailure(peripheralID: peripheralID)
    }

    func recordDisconnectError(peripheralID: String, at date: Date) {
        connectionScheduler.recordDisconnectError(peripheralID: peripheralID, at: date)
    }

    func recordRecentPeripheral(_ peripheral: CBPeripheral, peripheralID: String, at date: Date) {
        recentPeripheralCache.record(peripheral, peripheralID: peripheralID, at: date)
    }

    func pruneConnectionTimeouts(before cutoff: Date) {
        connectionScheduler.pruneConnectionTimeouts(before: cutoff)
    }

    /// Drops the candidate queue, backoff state, RSSI adaptation and the duty
    /// cycle. The recent-peripheral cache survives: it is what lets a restarted
    /// role arm wake-on-proximity connects.
    func reset() {
        stopDutyCycle()
        connectionScheduler.reset()
        lastTrafficAt = nil
        #if os(iOS)
        expectedCancelledConnects.removeAll()
        #endif
    }

    /// A Bluetooth stack reset invalidates every `CBPeripheral` handle the
    /// cache holds; connecting one fails with "Device is invalid".
    func forgetRecentPeripherals() {
        recentPeripheralCache.removeAll()
    }

    // MARK: - Background wake-on-proximity

    /// Central slots iOS may hold as pending background connects.
    static func backgroundConnectBudget(
        maxCentralLinks: Int = BLEConfig.bleMaxCentralLinks,
        slotReserve: Int,
        connectedOrConnectingCount: Int
    ) -> Int {
        max(0, maxCentralLinks - slotReserve - connectedOrConnectingCount)
    }

    /// A pending connect older than the connect timeout. Nil attempt time marks
    /// an indefinite pending connect (background-armed or restored): always stale.
    static func isStalePendingConnect(
        lastConnectionAttempt: Date?,
        now: Date,
        timeout: TimeInterval = BLEConfig.bleConnectTimeoutSeconds
    ) -> Bool {
        let age = lastConnectionAttempt.map { now.timeIntervalSince($0) } ?? .infinity
        return age > timeout
    }

    #if os(iOS)
    /// Backgrounding hands the freed connection budget to iOS as pending
    /// connects against recently seen peers: the controller completes one
    /// whenever its peer comes into range, waking (or relaunching) the app.
    /// A couple of central slots stay reserved for connects driven by live
    /// background discovery - except on the disconnect re-arm path, which
    /// may consume the slot the disconnect itself just freed (a dense mesh
    /// with 4+ remaining links would otherwise compute a zero budget and
    /// never re-arm the lost peer).
    func armPendingBackgroundConnects(
        slotReserve: Int = BLEConfig.bleBackgroundPendingConnectSlotReserve
    ) {
        guard isRunning,
              let central,
              central.state == .poweredOn else { return }
        let budget = Self.backgroundConnectBudget(
            slotReserve: slotReserve,
            connectedOrConnectingCount: linkStateStore.connectedOrConnectingPeripheralCount
        )
        let now = Date()
        let targets = recentPeripheralCache.reconnectTargets(now: now, limit: budget) { [linkStateStore] peripheralID in
            let state = linkStateStore.state(forPeripheralID: peripheralID)
            return state?.isConnected == true || state?.isConnecting == true
        }
        guard !targets.isEmpty else { return }
        for target in targets {
            // lastConnectionAttempt stays nil: an indefinite pending
            // connect has no attempt clock, and nil marks it always-stale
            // so cancelStalePendingConnects() reclaims it on foreground
            // even after a quick background->foreground bounce.
            linkStateStore.beginConnecting(to: target.peripheral, rssi: nil, at: nil)
            target.peripheral.delegate = peripheralDelegate
            central.connect(target.peripheral, options: nil)
        }
        Log.bluetooth.info("armed \(targets.count, privacy: .public) pending background connect(s) for wake-on-proximity")
    }

    /// Foreground restores normal connection management: pending connects
    /// older than the connect timeout (including ones rebuilt by state
    /// restoration after a relaunch) are cancelled so live scanning and the
    /// scheduler take over. Anything still nearby is rediscovered within
    /// seconds by the allow-duplicates foreground scan.
    func cancelStalePendingConnects() {
        guard let central else { return }
        let now = Date()
        var cancelled = 0
        for state in linkStateStore.peripheralStates where state.isConnecting && !state.isConnected {
            guard Self.isStalePendingConnect(lastConnectionAttempt: state.lastConnectionAttempt, now: now) else {
                continue
            }
            let peripheralID = state.peripheral.identifier.uuidString
            expectedCancelledConnects[peripheralID] = now
            central.cancelPeripheralConnection(state.peripheral)
            delegate?.radioTearDownPeripheralLink(peripheralID)
            cancelled += 1
        }
        if cancelled > 0 {
            Log.bluetooth.info("cancelled \(cancelled, privacy: .public) stale pending connect(s) on foreground")
            tryConnectFromQueue()
        }
    }

    func consumeExpectedCancelledConnect(peripheralID: String, now: Date = Date()) -> Bool {
        expectedCancelledConnects = expectedCancelledConnects.filter {
            now.timeIntervalSince($0.value) < BLEConfig.bleExpectedCancelledConnectWindowSeconds
        }
        return expectedCancelledConnects.removeValue(forKey: peripheralID) != nil
    }
    #endif
}

// MARK: - Connection scheduling helpers

private extension BLEExistingConnectionState {
    init(_ state: BLECentralPeripheralLinkState) {
        self.init(
            isConnecting: state.isConnecting,
            isConnected: state.isConnected,
            lastConnectionAttempt: state.lastConnectionAttempt
        )
    }
}

private extension CBPeripheralState {
    var connectionSchedulerState: BLEPeripheralConnectionState {
        switch self {
        case .connected:
            return .connected
        case .connecting:
            return .connecting
        case .disconnected, .disconnecting:
            return .disconnected
        @unknown default:
            return .disconnected
        }
    }
}

// MARK: - Scan Duty Policy

enum BLEScanDutyPlan: Equatable {
    case continuous
    case dutyCycle(onDuration: TimeInterval, offDuration: TimeInterval)
}

enum BLEScanDutyPolicy {
    /// Whether losing a link must cancel the running duty cycle before the
    /// re-plan, so scanning gets a full "on" window to find the lost peer.
    /// Only a foreground duty cycle has a pending "off" to cancel; background
    /// scans are always continuous.
    static func restartsOnWindowAfterLinkLoss(appIsActive: Bool, dutyCycleRunning: Bool) -> Bool {
        appIsActive && dutyCycleRunning
    }

    static func plan(
        appIsActive: Bool,
        connectedCount: Int,
        hasRecentTraffic: Bool,
        highDegreeThreshold: Int = BLEConfig.bleHighDegreeThreshold,
        lowPowerMode: Bool = false
    ) -> BLEScanDutyPlan {
        // Low Power Mode duty-cycles only while a link is open: with none,
        // finding the first peer matters more than the saving. Bitchat
        // duty-cycled here whatever `connectedCount` was.
        if lowPowerMode && appIsActive && connectedCount > 0 && !hasRecentTraffic {
            if connectedCount >= highDegreeThreshold {
                return .dutyCycle(
                    onDuration: BLEConfig.bleDutyOnDurationLowPowerDense,
                    offDuration: BLEConfig.bleDutyOffDurationLowPowerDense
                )
            }
            return .dutyCycle(
                onDuration: BLEConfig.bleDutyOnDurationDense,
                offDuration: BLEConfig.bleDutyOffDurationDense
            )
        }

        // Keep scanning continuous while solo (`connectedCount == 0`) so a
        // foreground phone discovers slow backgrounded iOS peers (overflow-area
        // advertisements) immediately instead of sitting scan-off 10s of every
        // 15s. Once at least one peer is connected and traffic is quiet,
        // duty-cycle to conserve battery; background scans always stay
        // continuous because CoreBluetooth hardware-coalesces them.
        let shouldDutyCycle = appIsActive && connectedCount > 0 && !hasRecentTraffic

        guard shouldDutyCycle else {
            return .continuous
        }

        if connectedCount >= highDegreeThreshold {
            return .dutyCycle(
                onDuration: BLEConfig.bleDutyOnDurationDense,
                offDuration: BLEConfig.bleDutyOffDurationDense
            )
        }

        return .dutyCycle(
            onDuration: BLEConfig.bleDutyOnDuration,
            offDuration: BLEConfig.bleDutyOffDuration
        )
    }
}

// MARK: - Recent Peripheral Cache

/// Remembers recently seen peripherals so pending background connects can be
/// armed when the app leaves the foreground.
final class BLERecentPeripheralCache<Peripheral> {
    private struct Entry {
        let peripheral: Peripheral
        var lastSeen: Date
    }

    private var entries: [String: Entry] = [:]
    private let capacity: Int
    private let maxAge: TimeInterval

    init(
        capacity: Int = BLEConfig.bleRecentPeripheralCacheCap,
        maxAge: TimeInterval = BLEConfig.bleRecentPeripheralMaxAgeSeconds
    ) {
        self.capacity = capacity
        self.maxAge = maxAge
    }

    var count: Int { entries.count }

    func removeAll() {
        entries.removeAll()
    }

    func record(_ peripheral: Peripheral, peripheralID: String, at now: Date) {
        entries[peripheralID] = Entry(peripheral: peripheral, lastSeen: now)
        guard entries.count > capacity else { return }
        if let stalest = entries.min(by: { $0.value.lastSeen < $1.value.lastSeen }) {
            entries.removeValue(forKey: stalest.key)
        }
    }

    func reconnectTargets(
        now: Date,
        limit: Int,
        excluding: (String) -> Bool
    ) -> [(peripheralID: String, peripheral: Peripheral)] {
        let cutoff = now.addingTimeInterval(-maxAge)
        entries = entries.filter { $0.value.lastSeen >= cutoff }
        guard limit > 0 else { return [] }
        return entries
            .filter { !excluding($0.key) }
            .sorted { $0.value.lastSeen > $1.value.lastSeen }
            .prefix(limit)
            .map { (peripheralID: $0.key, peripheral: $0.value.peripheral) }
    }
}
