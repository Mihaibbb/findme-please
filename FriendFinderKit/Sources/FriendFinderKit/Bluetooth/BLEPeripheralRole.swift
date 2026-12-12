// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEService+LinkLayerPeripheralRole.swift @ 669d5ea
//
// Also lifted, from the same commit:
// - bitchat/Services/BLE/BLEService.swift (manager creation, restore identifier)
// - bitchat/Services/BLE/BLEService+OutboundTransport.swift (notifyOrEnqueueOnBLEQueue,
//   enqueuePendingNotification)
// - bitchat/Services/BLE/BLEService+Maintenance.swift and
//   BLEService+TransportConformance.swift (maintenance timer, background catch-up)
// - bitchat/Services/BLE/BLEService+LinkEventsAndReception.swift
//   (drainPendingNotificationsIfPossible)
// - bitchat/Services/BLE/BLERadioController.swift (advertisement data)
//
// Changes from Bitchat: one self-contained class instead of a `BLEService`
// extension; no announces, peer IDs, Noise, fragmentation or panic mode; a link
// opens when a central subscribes and closes when it unsubscribes; writes from
// a central that is not subscribed are dropped; frames larger than the
// central's `maximumUpdateValueLength` are refused instead of fragmented.
// Every manager state other than poweredOn drops all centrals (Bitchat did so
// only for poweredOff, unauthorized and resetting). Outbound: a frame is sent
// directly only when nothing is queued ahead of it; a full queue drops its
// oldest frame instead of starting Bitchat's 80-attempt retry chain; queued
// frames older than `blePeripheralQueuedFrameMaxAgeSeconds` are dropped; drops
// are counted. Background catch-up maintenance runs on `noteTraffic()`, which
// the facade calls for traffic on any link of either role.

@preconcurrency import CoreBluetooth
import Foundation

/// This phone as a GATT server: publishes the mesh service, advertises it,
/// receives frames that centrals write, and notifies frames to subscribed centrals.
///
/// Confined to the queue passed at init: every method, and every
/// CoreBluetooth delegate callback, runs there.
final class BLEPeripheralRole: NSObject, BLERole, CBPeripheralManagerDelegate, @unchecked Sendable {
    let role: LinkRole = .peripheral
    var onEvent: ((BLERoleEvent) -> Void)?
    private(set) var availability: LinkLayerAvailability = .unknown

    private let queue: DispatchQueue
    private let scheduler: BLEEngineScheduling
    private var manager: CBPeripheralManager?
    /// Our published (or restored) characteristic. nil until `poweredOn` builds
    /// the service, and again after power off, reset or a failed add.
    private var characteristic: CBMutableCharacteristic?
    /// Between `start()` and `stop()`. Plays the role of Bitchat's panic gate:
    /// while false, callbacks keep bookkeeping but never advertise or emit links.
    private var isStarted = false
    private var subscribers = BLEPeripheralSubscribers<CBCentral>()
    private var pendingWrites = BLEInboundWriteBuffer()
    private var pendingNotifications = BLEOutboundNotificationBuffer<CBCentral>()
    private var maintenanceWork: DispatchWorkItem?
    private var lastMaintenanceAt = Date()
    private var isAppActive = true
    private var backpressureLogCount = 0
    /// Frames dropped before reaching the radio: pushed out of a full queue or
    /// expired in it. Diagnostics only.
    private(set) var droppedFrameCount = 0
    private let logLimiter = BLELogRateLimiter(
        defaultMinimumInterval: BLEConfig.blePeripheralDroppedWriteLogInterval
    )

    init(queue: DispatchQueue, scheduler: BLEEngineScheduling? = nil) {
        self.queue = queue
        self.scheduler = scheduler ?? BLEEngineDispatchScheduler()
        super.init()
        self.scheduler.activate(engineQueue: queue)
    }

    deinit {
        maintenanceWork?.cancel()
        manager?.stopAdvertising()
    }

    // MARK: - BLERole

    func start() {
        assertOnQueue()
        guard !isStarted else { return }
        isStarted = true
        lastMaintenanceAt = Date()
        scheduleMaintenance()

        guard let manager else {
            // Callbacks (`willRestoreState`, then `peripheralManagerDidUpdateState`)
            // drive the rest: CoreBluetooth calls must wait for `poweredOn`.
            self.manager = Self.makeManager(delegate: self, queue: queue)
            return
        }
        // Restarted after `stop()`: the manager and its published service survive.
        if manager.state == .poweredOn {
            handlePoweredOn(manager)
        }
    }

    func stop() {
        assertOnQueue()
        guard isStarted else { return }
        isStarted = false
        maintenanceWork?.cancel()
        maintenanceWork = nil
        // As Bitchat's shutdown: stop advertising and drop queued notifications,
        // but keep the published service. Removing it would fire Service Changed
        // at centrals still connected, and `start()` reuses it.
        manager?.stopAdvertising()
        pendingNotifications.removeAll()
        pendingWrites.removeAll()
        let closed = subscribers.closeAll()
        Log.bluetooth.info("Peripheral stopped, closing \(closed.count, privacy: .public) link(s)")
        for id in closed {
            emit(.closed(Self.linkID(forCentral: id)))
        }
    }

    @discardableResult
    func send(_ frame: Data, to link: LinkID) -> Bool {
        assertOnQueue()
        guard isStarted,
              let centralID = Self.centralID(from: link),
              let central = subscribers.openCentral(for: centralID),
              let characteristic,
              let manager else {
            Log.bluetooth.notice("Dropping frame (\(frame.count, privacy: .public) bytes) for \(link.rawValue, privacy: .public): link not open")
            return false
        }
        let limit = central.maximumUpdateValueLength
        guard frame.count <= limit else {
            Log.bluetooth.error("Dropping frame (\(frame.count, privacy: .public) bytes) for \(link.rawValue, privacy: .public): above the link's limit of \(limit, privacy: .public)")
            return false
        }
        // Frames already queued go first, so the radio sees them in order.
        drainPendingNotifications(logPrefix: "Sent")
        if pendingNotifications.isEmpty,
           manager.updateValue(frame, for: characteristic, onSubscribedCentrals: [central]) {
            return true
        }
        // Notification queue full: queue the frame. `peripheralManagerIsReady
        // (toUpdateSubscribers:)` drains it.
        enqueuePendingNotification(frame, to: central)
        return true
    }

    func linkInfos() -> [LinkInfo] {
        assertOnQueue()
        return subscribers.openEntries.map { entry in
            LinkInfo(
                id: Self.linkID(forCentral: entry.id),
                role: .peripheral,
                rssi: nil,
                writeLimit: entry.central.maximumUpdateValueLength
            )
        }
    }

    func appDidEnterBackground() {
        assertOnQueue()
        isAppActive = false
    }

    func appDidBecomeActive() {
        assertOnQueue()
        isAppActive = true
    }

    func noteTraffic() {
        assertOnQueue()
        // The maintenance timer is suspended with the app, so a frame moving
        // while backgrounded means the radio woke us: use the wake window to
        // run the pass the timer would have run.
        if isStarted, Self.shouldRunBackgroundCatchUp(
            isAppActive: isAppActive,
            lastMaintenanceAt: lastMaintenanceAt,
            now: Date(),
            interval: BLEConfig.blePeripheralMaintenanceInterval
        ) {
            performMaintenance()
        }
    }

    // MARK: - CBPeripheralManagerDelegate

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        assertOnQueue()
        Log.bluetooth.debug("Peripheral manager state: \(peripheral.state.rawValue, privacy: .public)")
        updateAvailability(
            Self.linkAvailability(state: peripheral.state, authorization: CBPeripheralManager.authorization)
        )

        // Any state but poweredOn invalidates every subscription (power off,
        // reset, lost authorization, and anything unexpected): close the links
        // here, because no unsubscribe callback follows.
        if Self.dropsAllCentrals(on: peripheral.state) {
            dropAllCentrals()
        }

        switch peripheral.state {
        case .poweredOn:
            guard isStarted else { return }
            handlePoweredOn(peripheral)

        case .poweredOff:
            // Bluetooth was turned off - clean up peripheral state.
            // Subscribed centrals are now invalid.
            Log.bluetooth.info("Bluetooth powered off - cleaning up peripheral state")

        case .unauthorized:
            // User denied Bluetooth permission.
            Log.bluetooth.warning("Bluetooth unauthorized for peripheral role")

        case .unsupported:
            // Device doesn't support the BLE peripheral role.
            Log.bluetooth.error("Bluetooth LE peripheral role not supported")

        case .resetting:
            // CoreBluetooth drops all published GATT services on stack reset;
            // clear local state so the subsequent poweredOn rebuilds cleanly.
            Log.bluetooth.info("Bluetooth peripheral stack resetting")

        case .unknown:
            Log.bluetooth.debug("Peripheral Bluetooth state unknown (initializing)")

        @unknown default:
            Log.bluetooth.warning("Unknown peripheral Bluetooth state: \(peripheral.state.rawValue, privacy: .public)")
        }
    }

    #if os(iOS)
    func peripheralManager(_ peripheral: CBPeripheralManager, willRestoreState dict: [String: Any]) {
        assertOnQueue()
        let restoredServices = (dict[CBPeripheralManagerRestoredStateServicesKey] as? [CBMutableService]) ?? []
        let restoredAdvertisement = (dict[CBPeripheralManagerRestoredStateAdvertisementDataKey] as? [String: Any]) ?? [:]

        Log.bluetooth.info(
            "Peripheral restore: services=\(restoredServices.count, privacy: .public) advertisingDataKeys=\(restoredAdvertisement.keys.sorted().joined(separator: ","), privacy: .public)"
        )

        // Recover our published characteristic when the restored GATT database
        // already matches what poweredOn would publish, along with any centrals
        // still subscribed to it. Otherwise leave `characteristic` nil so
        // poweredOn rebuilds the service cleanly. Restored centrals open their
        // links once the role is usable (see `handlePoweredOn`).
        let snapshot = restoredServices.map(BLEPeripheralGATT.Service.init(snapshotOf:))
        if BLEPeripheralGATT.restoredTableMatches(snapshot),
           let restored = restoredServices.first?.characteristics?.first as? CBMutableCharacteristic {
            characteristic = restored
            for central in restored.subscribedCentrals ?? [] {
                subscribers.restore(id: central.identifier, central: central)
            }
            Log.bluetooth.info("Peripheral restore: reusing service, \(self.subscribers.count, privacy: .public) subscribed central(s)")
        } else {
            characteristic = nil
        }

        if isStarted, characteristic != nil, peripheral.state == .poweredOn, !peripheral.isAdvertising {
            peripheral.startAdvertising(BLEPeripheralGATT.advertisementData())
        }
    }
    #endif

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        assertOnQueue()
        if let error {
            characteristic = nil
            Log.bluetooth.error("Failed to add service: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard isStarted else {
            peripheral.stopAdvertising()
            return
        }
        // Start advertising after the service is confirmed added.
        Log.bluetooth.debug("Service added, starting advertising")
        peripheral.startAdvertising(BLEPeripheralGATT.advertisementData())
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        assertOnQueue()
        if let error {
            Log.bluetooth.error("Advertising failed to start: \(error.localizedDescription, privacy: .public)")
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        assertOnQueue()
        let link = Self.linkID(forCentral: central.identifier)
        let opened = subscribers.subscribe(
            id: central.identifier,
            central: central,
            open: isStarted && peripheral.state == .poweredOn
        )
        Log.bluetooth.info("Central subscribed link=\(link.rawValue, privacy: .public) opened=\(opened, privacy: .public)")
        if opened {
            emit(.opened(link))
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        assertOnQueue()
        let centralID = central.identifier
        let link = Self.linkID(forCentral: centralID)
        Log.bluetooth.info("Central unsubscribed link=\(link.rawValue, privacy: .public)")
        pendingNotifications.removeTarget { $0.identifier == centralID }
        pendingWrites.remove(for: centralID.uuidString)
        let wasOpen = subscribers.unsubscribe(id: centralID)

        // Ensure we're still advertising for other devices to find us.
        if isStarted, !peripheral.isAdvertising {
            Log.bluetooth.debug("Restarting advertising after central unsubscribed")
            peripheral.startAdvertising(BLEPeripheralGATT.advertisementData())
        }

        if wasOpen {
            emit(.closed(link))
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        assertOnQueue()
        guard isStarted else { return }
        drainPendingNotifications(logPrefix: "Sent")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        assertOnQueue()
        // IMPORTANT: Respond immediately to prevent timeouts!
        // We must respond within a few milliseconds or the central will timeout.
        for request in requests {
            peripheral.respond(to: request, withResult: .success)
        }
        guard isStarted, !requests.isEmpty else { return }

        // For long writes, CoreBluetooth may deliver several requests with
        // offsets. Combine per-central request values by offset before framing.
        let writes = requests.map {
            BLEPeripheralWrite(centralID: $0.central.identifier, offset: $0.offset, value: $0.value)
        }
        for group in BLEPeripheralWrite.groupByCentral(writes) {
            let link = Self.linkID(forCentral: group.centralID)
            // The central writes only after its side reports the link open,
            // which follows our subscribe callback. Anything else is dropped.
            guard subscribers.isOpen(group.centralID) else {
                pendingWrites.remove(for: group.centralID.uuidString)
                if logLimiter.shouldLog(key: "unsubscribed-write:\(link.rawValue)") {
                    Log.bluetooth.notice("Dropping write from \(link.rawValue, privacy: .public): central not subscribed")
                }
                continue
            }

            let result = pendingWrites.append(
                chunks: group.chunks,
                for: group.centralID.uuidString,
                capBytes: BLEConfig.blePeripheralPendingWriteBufferCapBytes
            )
            logWriteResult(result, link: link)
            for frame in result.frames {
                emit(.received(frame, from: link))
            }
        }
        // Background catch-up runs from `noteTraffic()`, which the facade
        // calls for every frame received.
    }

    // MARK: - Power and state

    private func handlePoweredOn(_ peripheral: CBPeripheralManager) {
        switch Self.poweredOnAction(
            hasPublishedCharacteristic: characteristic != nil,
            isAdvertising: peripheral.isAdvertising,
            subscribedCentralCount: subscribers.count
        ) {
        case let .reusePublishedService(shouldStartAdvertising, shouldOpenSubscribedCentrals):
            // CoreBluetooth already restored (or previously published) our
            // matching GATT service. Reusing it avoids tearing down the GATT
            // database and firing redundant Service Changed indications to
            // already-connected peers.
            if shouldStartAdvertising {
                peripheral.startAdvertising(BLEPeripheralGATT.advertisementData())
            }
            Log.bluetooth.debug("Reusing published BLE service (startedAdvertising=\(shouldStartAdvertising, privacy: .public), subscribedCentrals=\(self.subscribers.count, privacy: .public))")
            if shouldOpenSubscribedCentrals {
                for id in subscribers.openAll() {
                    emit(.opened(Self.linkID(forCentral: id)))
                }
            }

        case .rebuildAndAddService:
            // Remove any stale services first to ensure a clean GATT database.
            peripheral.removeAllServices()

            let newCharacteristic = CBMutableCharacteristic(
                type: BLEIdentifiers.characteristicUUID,
                properties: BLEPeripheralGATT.characteristicProperties,
                value: nil,
                permissions: BLEPeripheralGATT.characteristicPermissions
            )
            characteristic = newCharacteristic

            let service = CBMutableService(type: BLEIdentifiers.serviceUUID, primary: true)
            service.characteristics = [newCharacteristic]

            // Advertising starts in the didAdd delegate callback.
            Log.bluetooth.debug("Adding BLE service")
            peripheral.add(service)
        }
    }

    /// Power off, reset or loss of authorization: every subscription is gone.
    private func dropAllCentrals() {
        pendingNotifications.removeAll()
        pendingWrites.removeAll()
        characteristic = nil
        for id in subscribers.removeAll() {
            emit(.closed(Self.linkID(forCentral: id)))
        }
    }

    private func updateAvailability(_ newValue: LinkLayerAvailability) {
        guard newValue != availability else { return }
        availability = newValue
        emit(.availabilityChanged(newValue))
    }

    // MARK: - Outbound

    /// Queues a frame the radio refused. A full queue drops its oldest frame
    /// (Bitchat retried the new one for up to about 81 s instead).
    private func enqueuePendingNotification(_ data: Data, to central: CBCentral) {
        let result = pendingNotifications.enqueue(
            data: data,
            targets: [central],
            capCount: BLEConfig.blePeripheralPendingNotificationsCapCount
        )
        switch result {
        case .enqueued(let count):
            logBackpressureSampled("Queued frame (pending=\(count))")
        case .enqueuedDroppingOldest(let count):
            recordDroppedFrames(1, reason: "queue full", pending: count)
        }
    }

    private func drainPendingNotifications(logPrefix: String) {
        guard let characteristic, let manager, !pendingNotifications.isEmpty else { return }

        let drained = pendingNotifications.drain(
            maxAge: BLEConfig.blePeripheralQueuedFrameMaxAgeSeconds
        ) { notification in
            manager.updateValue(
                notification.data,
                for: characteristic,
                onSubscribedCentrals: notification.targets
            )
        }
        let sentCount = drained.sent
        if drained.expired > 0 {
            recordDroppedFrames(drained.expired, reason: "expired", pending: pendingNotifications.count)
        }

        if !pendingNotifications.isEmpty {
            logBackpressureSampled("Notification queue still full after \(sentCount) sent, \(pendingNotifications.count) still pending")
        } else if sentCount > 0 {
            logBackpressureSampled("\(logPrefix) \(sentCount) pending notifications from retry queue (0 still pending)")
        }
    }

    /// Counts frames dropped before reaching the radio and logs them, at most
    /// once per `blePeripheralDroppedFrameLogIntervalSeconds`.
    private func recordDroppedFrames(_ count: Int, reason: String, pending: Int) {
        droppedFrameCount &+= count
        if logLimiter.shouldLog(
            key: "dropped-frames",
            minimumInterval: BLEConfig.blePeripheralDroppedFrameLogIntervalSeconds
        ) {
            Log.bluetooth.notice("Dropped \(count, privacy: .public) queued notification(s) (\(reason, privacy: .public)); total dropped=\(self.droppedFrameCount, privacy: .public) pending=\(pending, privacy: .public)")
        }
    }

    private func logBackpressureSampled(_ message: @autoclosure () -> String) {
        backpressureLogCount += 1
        if backpressureLogCount == 1 ||
            backpressureLogCount.isMultiple(of: BLEConfig.blePeripheralBackpressureLogInterval) {
            let text = message()
            Log.bluetooth.debug("\(text, privacy: .public) [backpressure event #\(self.backpressureLogCount, privacy: .public)]")
        }
    }

    // MARK: - Inbound

    private func logWriteResult(_ result: BLEInboundWriteBuffer.AppendResult, link: LinkID) {
        let metadata = result.metadata
        switch result.status {
        case .complete, .waiting:
            break
        case .oversized:
            Log.bluetooth.warning("Dropping oversized pending write buffer (\(metadata.accumulatedBytes, privacy: .public) bytes) from \(link.rawValue, privacy: .public)")
        case .discontiguous:
            Log.bluetooth.warning("Dropping write with a gap (offsets \(metadata.offsets, privacy: .public)) from \(link.rawValue, privacy: .public)")
        case .invalidLength(let declared):
            Log.bluetooth.warning("Dropping write declaring a \(declared, privacy: .public)-byte frame from \(link.rawValue, privacy: .public)")
        }
        if result.discardedBytes > 0,
           logLimiter.shouldLog(
            key: "write-discarded:\(link.rawValue)",
            minimumInterval: BLEConfig.blePeripheralDiscardedBytesLogIntervalSeconds
           ) {
            Log.bluetooth.notice("Discarded \(result.discardedBytes, privacy: .public) trailing byte(s) from \(link.rawValue, privacy: .public)")
        }
        if result.status == .waiting {
            Log.bluetooth.debug("Accumulated write from \(link.rawValue, privacy: .public): size=\(metadata.accumulatedBytes, privacy: .public) (+\(metadata.appendedBytes, privacy: .public)) bytes, offsets=\(metadata.offsets, privacy: .public)")
        }
    }

    // MARK: - Maintenance

    private func scheduleMaintenance() {
        maintenanceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.maintenanceTick()
        }
        maintenanceWork = work
        scheduler.schedule(after: BLEConfig.blePeripheralMaintenanceInterval, execute: work)
    }

    private func maintenanceTick() {
        assertOnQueue()
        guard isStarted else { return }
        performMaintenance()
        scheduleMaintenance()
    }

    /// The part of Bitchat's `performMaintenance` that belongs to this role.
    private func performMaintenance() {
        lastMaintenanceAt = Date()
        if let manager, Self.shouldEnsureAdvertising(
            isStarted: isStarted,
            isPoweredOn: manager.state == .poweredOn,
            isAdvertising: manager.isAdvertising,
            subscribedCentralCount: subscribers.count
        ) {
            Log.bluetooth.debug("Maintenance: advertising had stopped, restarting")
            manager.startAdvertising(BLEPeripheralGATT.advertisementData())
        }
        // Periodically try to drain pending notifications as a backup in case
        // `peripheralManagerIsReady` callbacks are missed or delayed.
        drainPendingNotifications(logPrefix: "Periodic drain: sent")
    }

    // MARK: - Helpers

    private func emit(_ event: BLERoleEvent) {
        onEvent?(event)
    }

    private func assertOnQueue() {
        #if DEBUG
        dispatchPrecondition(condition: .onQueue(queue))
        #endif
    }

    private static func makeManager(delegate: CBPeripheralManagerDelegate, queue: DispatchQueue) -> CBPeripheralManager {
        #if os(iOS)
        let options: [String: Any] = [
            CBPeripheralManagerOptionRestoreIdentifierKey: BLEIdentifiers.peripheralRestoreIdentifier
        ]
        return CBPeripheralManager(delegate: delegate, queue: queue, options: options)
        #else
        return CBPeripheralManager(delegate: delegate, queue: queue)
        #endif
    }
}

// MARK: - Pure decisions

extension BLEPeripheralRole {
    static let linkIDPrefix = "p:"

    static func linkID(forCentral id: UUID) -> LinkID {
        LinkID(rawValue: linkIDPrefix + id.uuidString)
    }

    /// The central identifier inside a link ID this role made, or nil.
    static func centralID(from link: LinkID) -> UUID? {
        guard link.rawValue.hasPrefix(linkIDPrefix) else { return nil }
        return UUID(uuidString: String(link.rawValue.dropFirst(linkIDPrefix.count)))
    }

    /// Maps the manager's state, and the app's Bluetooth authorization, to
    /// what the link layer reports. A denied or restricted authorization wins
    /// over `unknown` (the state the manager can sit in before it is resolved).
    static func linkAvailability(
        state: CBManagerState,
        authorization: CBManagerAuthorization
    ) -> LinkLayerAvailability {
        switch state {
        case .poweredOn:
            return .ready
        case .poweredOff:
            return .poweredOff
        case .unauthorized:
            return .unauthorized
        case .unsupported:
            return .unsupported
        case .resetting, .unknown:
            switch authorization {
            case .denied, .restricted:
                return .unauthorized
            case .allowedAlways, .notDetermined:
                return .unknown
            @unknown default:
                return .unknown
            }
        @unknown default:
            return .unknown
        }
    }

    enum PoweredOnAction: Equatable {
        case reusePublishedService(
            shouldStartAdvertising: Bool,
            shouldOpenSubscribedCentrals: Bool
        )
        case rebuildAndAddService
    }

    /// Bitchat's `peripheralPoweredOnAction`. Where Bitchat announced to the
    /// subscribed centrals, this role opens their links.
    static func poweredOnAction(
        hasPublishedCharacteristic: Bool,
        isAdvertising: Bool,
        subscribedCentralCount: Int
    ) -> PoweredOnAction {
        guard hasPublishedCharacteristic else {
            return .rebuildAndAddService
        }
        return .reusePublishedService(
            shouldStartAdvertising: !isAdvertising,
            shouldOpenSubscribedCentrals: subscribedCentralCount > 0
        )
    }

    /// Maintenance restarts advertising when it stopped and nobody is
    /// subscribed. (Bitchat's condition was "the peer registry is empty".)
    static func shouldEnsureAdvertising(
        isStarted: Bool,
        isPoweredOn: Bool,
        isAdvertising: Bool,
        subscribedCentralCount: Int
    ) -> Bool {
        isStarted && isPoweredOn && !isAdvertising && subscribedCentralCount == 0
    }

    /// Every manager state but poweredOn invalidates the subscriptions, and no
    /// unsubscribe callback follows. Bitchat dropped them only on poweredOff,
    /// unauthorized and resetting.
    static func dropsAllCentrals(on state: CBManagerState) -> Bool {
        state != .poweredOn
    }

    /// Bitchat's `performBackgroundWakeMaintenanceIfStale`: at most one extra
    /// maintenance pass per interval, only while backgrounded.
    static func shouldRunBackgroundCatchUp(
        isAppActive: Bool,
        lastMaintenanceAt: Date,
        now: Date,
        interval: TimeInterval
    ) -> Bool {
        !isAppActive && now.timeIntervalSince(lastMaintenanceAt) >= interval
    }
}

// MARK: - GATT table

/// The GATT table this role publishes, and the check that a restored table is
/// exactly it.
enum BLEPeripheralGATT {
    static let characteristicProperties: CBCharacteristicProperties = [
        .notify, .write, .writeWithoutResponse, .read
    ]
    static let characteristicPermissions: CBAttributePermissions = [
        .readable, .writeable
    ]

    /// Service UUID only. No Local Name, for privacy.
    static func advertisementData() -> [String: Any] {
        [CBAdvertisementDataServiceUUIDsKey: [BLEIdentifiers.serviceUUID]]
    }

    struct Characteristic: Equatable {
        var uuid: CBUUID
        var properties: CBCharacteristicProperties
        /// nil when the restored object is not a `CBMutableCharacteristic`.
        var permissions: CBAttributePermissions?
    }

    struct Service: Equatable {
        var uuid: CBUUID
        var isPrimary: Bool
        var characteristics: [Characteristic]

        init(uuid: CBUUID, isPrimary: Bool, characteristics: [Characteristic]) {
            self.uuid = uuid
            self.isPrimary = isPrimary
            self.characteristics = characteristics
        }

        init(snapshotOf service: CBService) {
            self.init(
                uuid: service.uuid,
                isPrimary: service.isPrimary,
                characteristics: (service.characteristics ?? []).map { characteristic in
                    Characteristic(
                        uuid: characteristic.uuid,
                        properties: characteristic.properties,
                        permissions: (characteristic as? CBMutableCharacteristic)?.permissions
                    )
                }
            )
        }
    }

    /// True only when the restored GATT database already matches what
    /// `poweredOn` would publish: one primary service with our UUID holding one
    /// mutable characteristic with our UUID, properties and permissions (as in
    /// Bitchat, a superset of the expected flags is accepted). Anything else
    /// falls back to `removeAllServices()` + `add(service)`.
    static func restoredTableMatches(_ services: [Service]) -> Bool {
        guard services.count == 1,
              let service = services.first,
              service.uuid == BLEIdentifiers.serviceUUID,
              service.isPrimary,
              service.characteristics.count == 1,
              let restored = service.characteristics.first,
              restored.uuid == BLEIdentifiers.characteristicUUID,
              restored.properties.contains(characteristicProperties),
              let permissions = restored.permissions,
              permissions.contains(characteristicPermissions) else {
            return false
        }
        return true
    }
}

// MARK: - Inbound write grouping

/// The parts of a `CBATTRequest` the framing needs.
struct BLEPeripheralWrite: Equatable {
    var centralID: UUID
    var offset: Int
    var value: Data?

    struct Group: Equatable {
        var centralID: UUID
        var chunks: [BLEInboundWriteChunk]
    }

    /// Groups one callback's requests per central (in order of first
    /// appearance), sorted by offset ascending (ties keep delivery order),
    /// with empty values dropped.
    static func groupByCentral(_ writes: [BLEPeripheralWrite]) -> [Group] {
        var groups: [Group] = []
        var indexByCentral: [UUID: Int] = [:]
        var pending: [[(position: Int, write: BLEPeripheralWrite)]] = []
        for (position, write) in writes.enumerated() {
            if let index = indexByCentral[write.centralID] {
                pending[index].append((position, write))
            } else {
                indexByCentral[write.centralID] = pending.count
                pending.append([(position, write)])
                groups.append(Group(centralID: write.centralID, chunks: []))
            }
        }
        for index in groups.indices {
            groups[index].chunks = pending[index]
                .sorted { ($0.write.offset, $0.position) < ($1.write.offset, $1.position) }
                .compactMap { item in
                    guard let data = item.write.value, !data.isEmpty else { return nil }
                    return BLEInboundWriteChunk(offset: item.write.offset, data: data)
                }
        }
        return groups
    }
}

// MARK: - Subscribed centrals

/// Which centrals are subscribed to our characteristic, and which of those
/// links are open (`.opened` emitted, `.closed` not yet). Generic over the
/// central handle so it can be tested without CoreBluetooth objects.
///
/// A central can be subscribed but not open: restored by state restoration
/// before the role is usable, or subscribed while the role is stopped.
struct BLEPeripheralSubscribers<Central> {
    struct Entry {
        let id: UUID
        var central: Central
        var isOpen: Bool
    }

    private(set) var entries: [Entry] = []

    var count: Int { entries.count }

    var openEntries: [Entry] { entries.filter(\.isOpen) }

    func isOpen(_ id: UUID) -> Bool {
        entries.contains { $0.id == id && $0.isOpen }
    }

    func openCentral(for id: UUID) -> Central? {
        entries.first { $0.id == id && $0.isOpen }?.central
    }

    /// Records a subscription. Returns true when this call opened the link.
    mutating func subscribe(id: UUID, central: Central, open: Bool) -> Bool {
        if let index = entries.firstIndex(where: { $0.id == id }) {
            entries[index].central = central
            guard open, !entries[index].isOpen else { return false }
            entries[index].isOpen = true
            return true
        }
        entries.append(Entry(id: id, central: central, isOpen: open))
        return open
    }

    /// Records a central that state restoration reports as still subscribed.
    /// Its link opens with `openAll()` once the role is usable.
    mutating func restore(id: UUID, central: Central) {
        _ = subscribe(id: id, central: central, open: false)
    }

    /// Forgets a central. Returns true when its link was open.
    mutating func unsubscribe(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        return entries.remove(at: index).isOpen
    }

    /// Opens every subscribed link not yet open; returns their IDs in order.
    mutating func openAll() -> [UUID] {
        var opened: [UUID] = []
        for index in entries.indices where !entries[index].isOpen {
            entries[index].isOpen = true
            opened.append(entries[index].id)
        }
        return opened
    }

    /// Closes every open link but keeps the subscriptions (the role stopped;
    /// the centrals are still subscribed). Returns the IDs that were open.
    mutating func closeAll() -> [UUID] {
        var closed: [UUID] = []
        for index in entries.indices where entries[index].isOpen {
            entries[index].isOpen = false
            closed.append(entries[index].id)
        }
        return closed
    }

    /// Forgets every central. Returns the IDs whose links were open.
    mutating func removeAll() -> [UUID] {
        let open = entries.filter(\.isOpen).map(\.id)
        entries.removeAll()
        return open
    }
}
