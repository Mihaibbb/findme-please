// Adapted from Bitchat (Unlicense): bitchat/Services/TransportConfig.swift @ 669d5ea
import Foundation

/// Constants read by `BLEPeripheralRole`. Names carry a `blePeripheral` prefix so
/// they cannot collide with the central role's constants. Original values come
/// from Bitchat's `TransportConfig` (bitchat/Services/TransportConfig.swift @ 669d5ea)
/// unless marked as new.
extension BLEConfig {
    // MARK: Maintenance

    /// Bitchat: `bleMaintenanceInterval`. Original: 5 s.
    /// Bitchat stretches its timer to 15 s (20 s in Low Power Mode) when the
    /// whole transport is idle; this role alone cannot tell, so it stays at 5 s.
    static let blePeripheralMaintenanceInterval: TimeInterval = 5.0

    // MARK: Outbound notifications

    /// Bitchat: `blePendingNotificationsCapCount`. Original: 128.
    static let blePeripheralPendingNotificationsCapCount: Int = 128
    /// Bitchat: `bleNotificationRetryDelayMs`. Original: 25 ms.
    /// The retry waits `delay × attempt` when the pending queue is full.
    static let blePeripheralNotificationRetryDelayMs: Int = 25
    /// Bitchat: `bleNotificationRetryMaxAttempts`. Original: 80.
    static let blePeripheralNotificationRetryMaxAttempts: Int = 80
    /// Bitchat: `bleBackpressureLogInterval`. Original: 25.
    /// Backpressure logs fire on the first event and then every this many.
    static let blePeripheralBackpressureLogInterval: Int = 25

    // MARK: Inbound writes

    /// Bitchat: `blePendingWriteBufferCapBytes`. Original: 1_000_000 bytes.
    /// Ours: 512, the largest attribute value ATT allows. Bitchat reassembled
    /// fragments of large messages here; our frames are at most 180 bytes.
    static let blePeripheralPendingWriteBufferCapBytes: Int = 512

    // MARK: Logging

    /// New; no Bitchat equivalent. Minimum interval between two "dropped write
    /// from a central that is not subscribed" log lines for the same central.
    static let blePeripheralDroppedWriteLogInterval: TimeInterval = 10
}
