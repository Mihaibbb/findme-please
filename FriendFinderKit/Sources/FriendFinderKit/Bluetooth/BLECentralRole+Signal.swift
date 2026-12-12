// New, no Bitchat equivalent. Bitchat reads the signal strength only from scan results.
// A connected peripheral no longer advertises, so a link's signal is read from the link:
// `CBPeripheral.readRSSI()`. Only the central role can do this; iOS gives a peripheral
// manager no signal strength of its subscribers.
@preconcurrency import CoreBluetooth
import Foundation

/// Pure decision: when a link's signal strength is read again.
enum BLECentralSignalPolicy {
    static func isDue(priority: Bool, lastReadAt: Date?, now: Date) -> Bool {
        guard let lastReadAt else { return true }
        let elapsed = now.timeIntervalSince(lastReadAt)
        // A negative gap means the wall clock went back: read now.
        guard elapsed >= 0 else { return true }
        let interval = priority ? BLEConfig.bleSignalPriorityIntervalSeconds : BLEConfig.bleSignalIntervalSeconds
        return elapsed >= interval - BLEConfig.bleSignalDueSlackSeconds
    }

    /// The reading CoreBluetooth hands over, or nil when it is not one (127 means "not available").
    static func usableReading(_ value: Int) -> Int? {
        (-127 ... -1).contains(value) ? value : nil
    }
}

extension BLECentralRole {
    func setSignalPriority(_ links: Set<LinkID>) {
        assertOnQueue()
        signalPriorityLinks = links
        readSignalsIfDue(now: Date())
    }

    /// Starts the repeating look for due readings; it stops by itself when no link is open.
    func startSignalReadsIfNeeded() {
        assertOnQueue()
        guard isRunning, signalWorkItem == nil else { return }
        scheduleSignalTick()
    }

    func stopSignalReads() {
        signalWorkItem?.cancel()
        signalWorkItem = nil
        lastSignalReadAt.removeAll()
        signalPriorityLinks.removeAll()
    }

    private func scheduleSignalTick() {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRunning else { return }
            self.signalWorkItem = nil
            self.readSignalsIfDue(now: Date())
            if self.linkStateStore.openLinkCount > 0 {
                self.scheduleSignalTick()
            }
        }
        signalWorkItem = work
        scheduler.schedule(after: BLEConfig.bleSignalTickSeconds, execute: work)
    }

    /// Calls `readRSSI()` on every open, connected link whose reading is due.
    func readSignalsIfDue(now: Date) {
        assertOnQueue()
        guard isRunning else { return }
        for state in linkStateStore.peripheralStates where state.isOpen && state.peripheral.state == .connected {
            let peripheralID = state.peripheral.identifier.uuidString
            let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)
            guard BLECentralSignalPolicy.isDue(
                priority: signalPriorityLinks.contains(link),
                lastReadAt: lastSignalReadAt[peripheralID],
                now: now
            ) else { continue }
            lastSignalReadAt[peripheralID] = now
            state.peripheral.readRSSI()
        }
    }
}

extension BLECentralRole {
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        assertOnQueue()
        guard isRunning, error == nil, let value = BLECentralSignalPolicy.usableReading(RSSI.intValue) else { return }
        let peripheralID = peripheral.identifier.uuidString
        let now = Date()
        guard let state = linkStateStore.updatePeripheral(peripheralID, { state in
            state.rssi = value
            state.rssiReadAt = now
        }), state.isOpen else { return }
        emit(.signal(BLECentralLinkIDs.linkID(forPeripheralID: peripheralID), rssi: value, at: now))
    }
}
