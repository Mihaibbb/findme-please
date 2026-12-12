// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLELinkStateStore.swift @ 669d5ea
//
// Changes from Bitchat: central side only (subscribed centrals, PeerID and the
// direct-link snapshot types are gone); `isConnecting`/`isConnected` are derived
// from a `BLECentralLinkPhase`; `lastConnectedAt` (redundant-link policy) is gone;
// each entry keeps the last RSSI seen for the peripheral. Renamed with a
// `BLECentral` prefix so the peripheral role can keep its own store. No
// notification assembler per entry (each notification is decoded on its own);
// each entry tracks when its connect-to-open chain started and how many
// service-discovery retries it used, for the open deadline.
@preconcurrency import CoreBluetooth
import Foundation

struct BLECentralPeripheralLinkState {
    let peripheral: CBPeripheral
    var characteristic: CBCharacteristic?
    var phase: BLECentralLinkPhase
    var lastConnectionAttempt: Date?
    /// Last RSSI from discovery, in dBm.
    var rssi: Int?
    /// When `rssi` was read from the open link (`readRSSI`); nil while it is only the
    /// discovery value.
    var rssiReadAt: Date? = nil
    /// When the connected peripheral entered the discover → subscribe chain
    /// (connect, restored rediscovery or service change). Nil when no open
    /// deadline runs: not connected yet, restored before poweredOn, or the
    /// connection was already cancelled for missing it.
    var chainStartedAt: Date? = nil
    /// Service-discovery retries used since the chain started.
    var serviceDiscoveryRetries: Int = 0

    var isConnecting: Bool { phase.isConnecting }
    var isConnected: Bool { phase.isConnected }
    var isOpen: Bool { phase.isOpen }
}

/// Owns the PHYSICAL state of the peripheral connections this phone holds as
/// central: CB object handles, connect lifecycles and characteristics. The store has no internal locking: every access must happen on
/// the single owning queue (the Bluetooth queue). Call `assumeOwnership(of:)`
/// to have debug builds trap any access from the wrong queue.
final class BLECentralLinkStateStore {
    private(set) var peripherals: [String: BLECentralPeripheralLinkState] = [:]

    #if DEBUG
    private var ownerQueue: DispatchQueue?
    #endif

    /// Pin the store to its owning queue. Debug-only enforcement; release
    /// builds are unchanged.
    func assumeOwnership(of queue: DispatchQueue) {
        #if DEBUG
        ownerQueue = queue
        #endif
    }

    @inline(__always)
    private func assertOwned() {
        #if DEBUG
        if let queue = ownerQueue {
            dispatchPrecondition(condition: .onQueue(queue))
        }
        #endif
    }

    var peripheralStates: [BLECentralPeripheralLinkState] {
        assertOwned()
        return Array(peripherals.values)
    }

    var hasActiveLinks: Bool {
        assertOwned()
        return peripherals.values.contains { $0.isConnected }
    }

    var connectedOrConnectingPeripheralCount: Int {
        assertOwned()
        var count = 0
        for state in peripherals.values where state.isConnected || state.isConnecting {
            count += 1
        }
        return count
    }

    var openLinkCount: Int {
        assertOwned()
        return peripherals.values.reduce(0) { $0 + ($1.isOpen ? 1 : 0) }
    }

    func state(forPeripheralID peripheralID: String) -> BLECentralPeripheralLinkState? {
        assertOwned()
        return peripherals[peripheralID]
    }

    func setPeripheralState(_ state: BLECentralPeripheralLinkState, for peripheralID: String) {
        assertOwned()
        peripherals[peripheralID] = state
    }

    @discardableResult
    func updatePeripheral(
        _ peripheralID: String,
        _ update: (inout BLECentralPeripheralLinkState) -> Void
    ) -> BLECentralPeripheralLinkState? {
        assertOwned()
        guard peripherals[peripheralID] != nil else { return nil }
        update(&peripherals[peripheralID]!)
        return peripherals[peripheralID]
    }

    func beginConnecting(to peripheral: CBPeripheral, rssi: Int?, at date: Date?) {
        setPeripheralState(
            BLECentralPeripheralLinkState(
                peripheral: peripheral,
                characteristic: nil,
                phase: .connecting,
                lastConnectionAttempt: date,
                rssi: rssi
            ),
            for: peripheral.identifier.uuidString
        )
    }

    /// `didConnect`: creates the entry when the connect was not ours (e.g. a
    /// pending connect from a previous process completing after restoration).
    func ensureEntry(for peripheral: CBPeripheral) {
        let peripheralID = peripheral.identifier.uuidString
        guard state(forPeripheralID: peripheralID) == nil else { return }
        setPeripheralState(
            BLECentralPeripheralLinkState(
                peripheral: peripheral,
                characteristic: nil,
                phase: .connecting,
                lastConnectionAttempt: nil,
                rssi: nil
            ),
            for: peripheralID
        )
    }

    func updateRSSI(_ rssi: Int, forPeripheralID peripheralID: String) {
        updatePeripheral(peripheralID) { $0.rssi = rssi }
    }

    @discardableResult
    func removePeripheral(_ peripheralID: String) -> BLECentralPeripheralLinkState? {
        assertOwned()
        return peripherals.removeValue(forKey: peripheralID)
    }

    func clearPeripherals() {
        assertOwned()
        peripherals.removeAll()
    }
}
