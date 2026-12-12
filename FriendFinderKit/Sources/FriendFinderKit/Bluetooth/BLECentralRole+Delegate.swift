// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEService+LinkLayerCentralRole.swift @ 669d5ea
//
// Changes from Bitchat:
// - The connect → discoverServices → discoverCharacteristics → setNotifyValue
//   chain runs through `BLECentralLinkMachine`; the CoreBluetooth calls and
//   their order are unchanged.
// - Where Bitchat sends an announce after subscribing, we emit nothing until
//   `didUpdateNotificationStateFor` confirms notify; then `.opened(link)`.
//   `.closed(link)` on disconnect, notify off, service invalidation, power off.
// - Notifications reach the layer above only on an open link, re-framed by
//   `NotificationStreamAssembler` on our header; frames are not decoded here.
// - Panic latch, peer bookkeeping, link events and fragment scan pauses are gone.
@preconcurrency import CoreBluetooth
import Foundation

// MARK: - CBCentralManagerDelegate

extension BLECentralRole {
    #if os(iOS)
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        assertOnQueue()
        let restoredPeripherals = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        guard isRunning else {
            // Restored into a stopped role: nothing may stay pending. Commands
            // are dropped before poweredOn, so this is best effort.
            return
        }
        let restoredServices = (dict[CBCentralManagerRestoredStateScanServicesKey] as? [CBUUID]) ?? []
        let restoredOptions = (dict[CBCentralManagerRestoredStateScanOptionsKey] as? [String: Any]) ?? [:]
        let allowDuplicates = restoredOptions[CBCentralManagerScanOptionAllowDuplicatesKey] as? Bool

        Log.bluetooth.info("central restore: peripherals=\(restoredPeripherals.count, privacy: .public) services=\(restoredServices.count, privacy: .public) allowDuplicates=\(String(describing: allowDuplicates), privacy: .public)")

        let now = Date()
        for peripheral in restoredPeripherals {
            let identifier = peripheral.identifier.uuidString
            peripheral.delegate = self
            if linkStateStore.state(forPeripheralID: identifier) == nil,
               let phase = BLECentralLinkMachine.restoredPhase(for: peripheral.state) {
                linkStateStore.setPeripheralState(
                    BLECentralPeripheralLinkState(
                        peripheral: peripheral,
                        characteristic: nil,
                        phase: phase,
                        // Nil: a restored pending connect has no attempt clock and
                        // is reclaimed as stale on foreground.
                        lastConnectionAttempt: nil,
                        assembler: NotificationStreamAssembler(),
                        rssi: nil
                    ),
                    for: identifier
                )
            }

            // Restored peripherals are the freshest wake-on-proximity
            // candidates we have after a relaunch - without this the cache
            // starts empty and backgrounding right after a restore arms
            // nothing. Service rediscovery for restored-connected links waits
            // for poweredOn: CoreBluetooth drops commands issued during
            // restoration (API MISUSE warnings).
            radio.recordRecentPeripheral(peripheral, peripheralID: identifier, at: now)
        }

        if central.state == .poweredOn {
            radio.startScanning()
        }
    }
    #endif

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        assertOnQueue()
        updateAvailability(BLECentralAvailabilityMapping.availability(
            state: central.state,
            authorization: CBManager.authorization
        ))

        switch central.state {
        case .poweredOn:
            Log.bluetooth.info("central powered on")
            guard isRunning else { return }
            // Links restored as connected have no characteristic in the new
            // process; without rediscovery they sit connected-but-unusable
            // until the peer disconnects. Runs here (not willRestoreState)
            // because commands issued before poweredOn are dropped.
            for state in linkStateStore.peripheralStates
            where state.phase.awaitsCharacteristic && state.peripheral.state == .connected {
                let link = BLECentralLinkIDs.linkID(forPeripheralID: state.peripheral.identifier.uuidString)
                Log.bluetooth.info("rediscovering services on restored link=\(link.rawValue, privacy: .public)")
                apply(.poweredOn, to: state.peripheral)
            }

            // Start scanning - allow duplicates for faster discovery when active
            radio.startScanning()

        case .poweredOff:
            // CoreBluetooth has already transitioned out of poweredOn. Do
            // not issue stop/cancel commands now; they are rejected as API
            // misuse. Retire our link state locally instead.
            Log.bluetooth.info("Bluetooth powered off - cleaning up central state")
            retireAllLinksLocally()

        case .unauthorized:
            // User denied Bluetooth permission
            Log.bluetooth.warning("Bluetooth unauthorized - user denied permission")
            retireAllLinksLocally()

        case .unsupported:
            Log.bluetooth.error("Bluetooth LE not supported on this device")

        case .resetting:
            // Bluetooth stack is resetting - will get another state update when done
            Log.bluetooth.info("Bluetooth stack resetting")

        case .unknown:
            Log.bluetooth.debug("Bluetooth state unknown (initializing)")

        @unknown default:
            Log.bluetooth.warning("unknown Bluetooth state \(central.state.rawValue, privacy: .public)")
        }
    }

    private func retireAllLinksLocally() {
        radio.stopDutyCycle()
        let states = linkStateStore.peripheralStates
        for state in states {
            pendingPeripheralWrites.discardAll(for: state.peripheral.identifier.uuidString)
        }
        linkStateStore.clearPeripherals()
        for state in states where state.isOpen {
            emit(.closed(BLECentralLinkIDs.linkID(forPeripheralID: state.peripheral.identifier.uuidString)))
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        assertOnQueue()
        radio.handleDiscovery(peripheral, advertisementData: advertisementData, rssi: RSSI)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        assertOnQueue()
        guard isRunning else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        let peripheralID = peripheral.identifier.uuidString
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)

        // A connect completing while backgrounded is the wake-on-proximity
        // path doing its job - worth an info line for field verification.
        if !isAppActive {
            Log.bluetooth.info("background wake: connected while backgrounded link=\(link.rawValue, privacy: .public)")
        }

        // Update state to connected
        linkStateStore.ensureEntry(for: peripheral)
        peripheral.delegate = self
        wakeMaintenanceCadenceIfNeeded()

        // Reset backoff state on success
        radio.recordConnectionSuccess(peripheralID: peripheralID)

        Log.bluetooth.info("connected link=\(link.rawValue, privacy: .public)")

        // Discover services
        apply(.didConnect, to: peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        assertOnQueue()
        let peripheralID = peripheral.identifier.uuidString
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)

        Log.bluetooth.info("disconnected link=\(link.rawValue, privacy: .public) error=\(error?.localizedDescription ?? "none", privacy: .public)")

        // If disconnect carried an error (often timeout), apply short backoff to avoid thrash
        if error != nil {
            radio.recordDisconnectError(peripheralID: peripheralID, at: Date())
        }

        // Retain the handle: a dropped link is the best wake-on-proximity
        // candidate if the app backgrounds before the peer returns.
        radio.recordRecentPeripheral(peripheral, peripheralID: peripheralID, at: Date())

        #if os(iOS)
        // Link lost while backgrounded (peer walked away): re-arm a pending
        // connect during this wake window so the peer's return wakes us again.
        // Delayed past the disconnect-settle window to avoid reconnect thrash
        // at range edge.
        if !isAppActive {
            scheduler.schedule(after: BLEConfig.bleDisconnectDiscoveryIgnoreSeconds) { [weak self] in
                guard let self, !self.isAppActive else { return }
                // Reserve 0: use the slot this disconnect freed even in a
                // dense mesh, so the lost peer can wake us when it returns.
                self.radio.armPendingBackgroundConnects(slotReserve: 0)
            }
        }
        #endif

        // Physical teardown now (emits `.closed` if the link was open). The scan
        // restart and connect-slot refill below respond to the physical drop.
        discardPeripheralLinkPhysical(peripheralID)

        // Restart scanning with allow duplicates for faster rediscovery
        if isRunning, centralManager?.state == .poweredOn {
            // Stop and restart scanning to ensure we get fresh discovery events
            centralManager?.stopScan()
            scheduler.schedule(after: BLEConfig.bleRestartScanDelaySeconds) { [weak self] in
                self?.radio.startScanning()
            }
        }
        // Attempt to fill freed slot from queue
        queue.async { [weak self] in self?.radio.tryConnectFromQueue() }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        assertOnQueue()
        let peripheralID = peripheral.identifier.uuidString
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)

        // Clean up the references.
        discardPeripheralLinkPhysical(peripheralID)

        #if os(iOS)
        if radio.consumeExpectedCancelledConnect(peripheralID: peripheralID) {
            Log.bluetooth.debug("cleared cancelled stale pending connect link=\(link.rawValue, privacy: .public)")
            queue.async { [weak self] in self?.radio.tryConnectFromQueue() }
            return
        }
        #endif

        Log.bluetooth.error("failed to connect link=\(link.rawValue, privacy: .public) error=\(error?.localizedDescription ?? "unknown", privacy: .public)")
        radio.recordConnectionFailure(peripheralID: peripheralID)
        // Try next candidate
        queue.async { [weak self] in self?.radio.tryConnectFromQueue() }
    }
}

// MARK: - CBPeripheralDelegate

extension BLECentralRole {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        assertOnQueue()
        guard isRunning else { return }
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
        let result: BLECentralServiceDiscovery
        if let error {
            Log.bluetooth.error("error discovering services link=\(link.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            result = .failed
        } else if let services = peripheral.services {
            result = services.contains(where: { $0.uuid == BLEIdentifiers.serviceUUID }) ? .found : .serviceMissing
        } else {
            Log.bluetooth.warning("no services discovered link=\(link.rawValue, privacy: .public)")
            result = .noServices
        }
        apply(.servicesDiscovered(result), to: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        assertOnQueue()
        guard isRunning, service.uuid == BLEIdentifiers.serviceUUID else { return }
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
        if let error {
            Log.bluetooth.error("error discovering characteristics link=\(link.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            apply(.characteristicsDiscovered(.failed), to: peripheral)
            return
        }

        guard let characteristic = service.characteristics?.first(where: { $0.uuid == BLEIdentifiers.characteristicUUID }) else {
            Log.bluetooth.warning("no matching characteristic link=\(link.rawValue, privacy: .public)")
            apply(.characteristicsDiscovered(.characteristicMissing), to: peripheral)
            return
        }

        // Verify the characteristic takes the writes we send (Bitchat checked
        // `.write`; we only ever write without response).
        if !characteristic.properties.contains(.writeWithoutResponse) {
            Log.bluetooth.warning("characteristic does not support write without response link=\(link.rawValue, privacy: .public)")
        }
        let supportsNotify = characteristic.properties.contains(.notify)
        if !supportsNotify {
            Log.bluetooth.warning("characteristic does not support notifications link=\(link.rawValue, privacy: .public)")
        }

        // Store the characteristic and subscribe for notifications.
        apply(.characteristicsDiscovered(.found(supportsNotify: supportsNotify)), to: peripheral, characteristic: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        assertOnQueue()
        guard isRunning else { return }
        if let error {
            Log.bluetooth.error("error receiving notification: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard characteristic.uuid == BLEIdentifiers.characteristicUUID else { return }

        guard let data = characteristic.value, !data.isEmpty else {
            Log.bluetooth.warning("no data in notification")
            return
        }

        bufferNotificationChunk(data, from: peripheral)
    }

    private func bufferNotificationChunk(_ chunk: Data, from peripheral: CBPeripheral) {
        let peripheralID = peripheral.identifier.uuidString
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)

        let appended = linkStateStore.modifyPeripheral(peripheralID) { state -> NotificationStreamAssembler.AppendResult? in
            guard BLECentralLinkMachine.deliversNotifications(in: state.phase) else { return nil }
            return state.assembler.append(chunk)
        }
        guard let result = appended ?? nil else {
            if logRateLimiter.shouldLog(key: "notify-not-open:\(peripheralID)") {
                Log.bluetooth.warning("dropping notification on link that is not open link=\(link.rawValue, privacy: .public) bytes=\(chunk.count, privacy: .public)")
            }
            return
        }

        if !result.droppedPrefixes.isEmpty {
            Log.bluetooth.warning("dropped \(result.droppedPrefixes.count, privacy: .public) byte(s) from notification stream link=\(link.rawValue, privacy: .public)")
        }
        if result.reset {
            Log.bluetooth.error("invalid frame length or stalled frame; reset notification stream link=\(link.rawValue, privacy: .public)")
        }

        if !result.frames.isEmpty {
            radio.noteTraffic(at: Date())
        }
        for frame in result.frames {
            // The layer above may close the link (stop()) while handling a frame.
            guard linkStateStore.state(forPeripheralID: peripheralID)?.isOpen == true else { break }
            emit(.received(frame, from: link))
        }

        // The maintenance timer is suspended with the app, so a frame arriving
        // while backgrounded means the radio woke us - use the wake window to
        // run the pass the timer would have run.
        if !isAppActive {
            performBackgroundWakeMaintenanceIfStale()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        // Only writes with response report here; we write without response.
        if let error {
            let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
            Log.bluetooth.error("write failed link=\(link.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        assertOnQueue()
        guard isRunning else { return }
        // Resume queued writes for this peripheral - called when
        // canSendWriteWithoutResponse becomes true again
        if logRateLimiter.shouldLog(key: "peripheral-ready:\(peripheral.identifier.uuidString)") {
            let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
            Log.bluetooth.debug("ready for more writes link=\(link.rawValue, privacy: .public)")
        }
        drainPendingWrites(for: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        assertOnQueue()
        guard isRunning else { return }
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
        Log.bluetooth.warning("services modified link=\(link.rawValue, privacy: .public)")

        let shouldRediscover = BLECentralLinkMachine.shouldRediscoverService(
            invalidatedServiceUUIDs: invalidatedServices.map(\.uuid),
            cachedServiceUUIDs: peripheral.services?.map(\.uuid)
        )
        if shouldRediscover {
            Log.bluetooth.debug("our service changed, rediscovering link=\(link.rawValue, privacy: .public)")
        }
        apply(.servicesModified(affectsOurService: shouldRediscover), to: peripheral)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        assertOnQueue()
        guard isRunning, characteristic.uuid == BLEIdentifiers.characteristicUUID else { return }
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheral.identifier.uuidString)
        if let error {
            Log.bluetooth.error("error updating notification state link=\(link.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
        } else {
            Log.bluetooth.debug("notification state link=\(link.rawValue, privacy: .public) \(characteristic.isNotifying ? "ON" : "OFF", privacy: .public)")
        }
        apply(
            .notificationStateUpdated(isNotifying: characteristic.isNotifying, failed: error != nil),
            to: peripheral,
            characteristic: characteristic
        )
    }
}

// MARK: - State machine driver

extension BLECentralRole {
    /// Feeds one input to the peripheral's link machine and carries out the
    /// resulting CoreBluetooth calls and events, in order.
    func apply(
        _ input: BLECentralLinkInput,
        to peripheral: CBPeripheral,
        characteristic: CBCharacteristic? = nil
    ) {
        let peripheralID = peripheral.identifier.uuidString
        guard let current = linkStateStore.state(forPeripheralID: peripheralID) else { return }
        let transition = BLECentralLinkMachine.next(from: current.phase, on: input)
        linkStateStore.updatePeripheral(peripheralID) { $0.phase = transition.phase }
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)

        for command in transition.commands {
            switch command {
            case .discoverServices:
                peripheral.discoverServices([BLEIdentifiers.serviceUUID])

            case .retryDiscoverServices(let delay):
                // Retry service discovery on the Bluetooth queue after a delay
                scheduler.schedule(after: delay) { [weak self] in
                    guard let self, self.isRunning, peripheral.state == .connected else { return }
                    peripheral.discoverServices([BLEIdentifiers.serviceUUID])
                }

            case .discoverCharacteristics:
                guard let service = peripheral.services?.first(where: { $0.uuid == BLEIdentifiers.serviceUUID }) else {
                    continue
                }
                peripheral.discoverCharacteristics([BLEIdentifiers.characteristicUUID], for: service)

            case .storeCharacteristic:
                guard let characteristic else { continue }
                linkStateStore.updatePeripheral(peripheralID) { $0.characteristic = characteristic }

            case .subscribe:
                guard let characteristic else { continue }
                peripheral.setNotifyValue(true, for: characteristic)
                Log.bluetooth.debug("subscribing link=\(link.rawValue, privacy: .public)")

            case .forgetCharacteristic:
                pendingPeripheralWrites.discardAll(for: peripheralID)
                linkStateStore.updatePeripheral(peripheralID) {
                    $0.characteristic = nil
                    $0.assembler = NotificationStreamAssembler()
                }

            case .cancelConnection:
                // Not one of our phones - disconnect
                centralManager?.cancelPeripheralConnection(peripheral)

            case .emitOpened:
                let limit = peripheral.maximumWriteValueLength(for: .withoutResponse)
                Log.bluetooth.info("link open link=\(link.rawValue, privacy: .public) writeLimit=\(limit, privacy: .public)")
                emit(.opened(link))

            case .emitClosed:
                pendingPeripheralWrites.discardAll(for: peripheralID)
                linkStateStore.updatePeripheral(peripheralID) { $0.assembler = NotificationStreamAssembler() }
                Log.bluetooth.info("link closed link=\(link.rawValue, privacy: .public)")
                emit(.closed(link))
            }
        }
    }
}
