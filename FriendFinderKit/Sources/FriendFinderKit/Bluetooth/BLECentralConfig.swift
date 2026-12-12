import Foundation

/// Constants read only by the central role. Names and original values come from
/// Bitchat's `TransportConfig` (bitchat/Services/TransportConfig.swift @ 669d5ea)
/// unless a comment names the Bitchat file holding the original literal.
extension BLEConfig {
    // MARK: Connecting

    /// Bitchat: `bleConnectTimeoutSeconds`. Original: 8 s. Foreground only; a
    /// backgrounded connect is left pending for wake-on-proximity.
    static let bleConnectTimeoutSeconds: TimeInterval = 8
    /// Bitchat: `bleRestartScanDelaySeconds`. Original: 0.1 s.
    static let bleRestartScanDelaySeconds: TimeInterval = 0.1
    /// Bitchat: `bleConnectTimeoutBackoffWindowSeconds`. Original: 120 s.
    static let bleConnectTimeoutBackoffWindowSeconds: TimeInterval = 120
    /// Bitchat: literal `0.5` in `peripheral(_:didDiscoverServices:)`
    /// (BLEService+LinkLayerCentralRole.swift). Original: 0.5 s.
    static let bleServiceDiscoveryRetryDelaySeconds: TimeInterval = 0.5
    /// Bitchat: literal `10.0` in `consumeExpectedCancelledConnect`
    /// (BLERadioController.swift). Original: 10 s.
    static let bleExpectedCancelledConnectWindowSeconds: TimeInterval = 10

    // MARK: Scanning

    /// Bitchat: `bleDutyOnDuration`. Original: 5 s.
    static let bleDutyOnDuration: TimeInterval = 5
    /// Bitchat: `bleDutyOffDuration`. Original: 10 s.
    static let bleDutyOffDuration: TimeInterval = 10
    /// Bitchat: `bleDutyOnDurationDense`. Original: 3 s.
    static let bleDutyOnDurationDense: TimeInterval = 3
    /// Bitchat: `bleDutyOffDurationDense`. Original: 15 s.
    static let bleDutyOffDurationDense: TimeInterval = 15
    /// Bitchat: literal `2.0` in `BLEScanDutyPolicy.plan` (BLERadioController.swift),
    /// Low Power Mode with a dense mesh. Original: 2 s.
    static let bleDutyOnDurationLowPowerDense: TimeInterval = 2
    /// Bitchat: literal `20.0` in `BLEScanDutyPolicy.plan` (BLERadioController.swift),
    /// Low Power Mode with a dense mesh. Original: 20 s.
    static let bleDutyOffDurationLowPowerDense: TimeInterval = 20
    /// Bitchat: `bleHighDegreeThreshold`. Original: 6.
    static let bleHighDegreeThreshold: Int = 6
    /// Bitchat: `bleRecentTrafficForceScanSeconds`. Original: 10 s.
    static let bleRecentTrafficForceScanSeconds: TimeInterval = 10

    // MARK: Background wake-on-proximity

    /// Bitchat: `bleRecentPeripheralCacheCap`. Original: 16.
    static let bleRecentPeripheralCacheCap: Int = 16
    /// Bitchat: `bleRecentPeripheralMaxAgeSeconds`. Original: 15 min.
    static let bleRecentPeripheralMaxAgeSeconds: TimeInterval = 15 * 60
    /// Bitchat: `bleBackgroundPendingConnectSlotReserve`. Original: 2.
    static let bleBackgroundPendingConnectSlotReserve: Int = 2

    // MARK: Maintenance

    /// Bitchat: `bleMaintenanceInterval`. Original: 5 s.
    static let bleCentralMaintenanceInterval: TimeInterval = 5
    /// Bitchat: literal `15.0` in `updateMaintenanceCadence(isIdle:)`
    /// (BLEService+TransportConformance.swift). Original: 15 s.
    static let bleCentralMaintenanceIdleInterval: TimeInterval = 15
    /// Bitchat: literal `20.0` in `updateMaintenanceCadence(isIdle:)`, idle under
    /// Low Power Mode (BLEService+TransportConformance.swift). Original: 20 s.
    static let bleCentralMaintenanceIdleIntervalLowPower: TimeInterval = 20
    /// Bitchat: `cycle.isMultiple(of: 3)` in `BLEMaintenancePolicy.plan`
    /// (BLEMaintenancePolicy.swift). Original: every 3 cycles.
    static let bleCentralMaintenanceCleanupEveryCycles: Int = 3

    // MARK: Buffers

    /// Bitchat: `blePendingWriteBufferCapBytes`. Original: 1,000,000 bytes.
    /// Demo value. Bitchat: 1,000,000. Frames are at most 180 bytes and a queued
    /// position goes stale in seconds; 4 KiB holds about 22 full-size frames.
    static let bleCentralPendingWriteBufferCapBytes: Int = 4_096
    /// Bitchat: `bleNotificationAssemblerHardCapBytes`. Original: 8 MiB.
    /// Demo value. Bitchat: 8 MiB (sized for fragments and files). Bounds the bytes
    /// buffered for one peripheral: one notification (at most 512 bytes) plus one
    /// partial frame (under 180 bytes) fits. A single frame is capped separately
    /// at `MeshFrame.maxEncodedSize`.
    static let bleNotificationAssemblerBufferCapBytes: Int = 1_024
    /// Bitchat: `bleAssemblerStallResetMs`. Original: 250 ms.
    static let bleAssemblerStallResetMs: Int = 250

    // MARK: Logging

    /// Bitchat: `BLELogRateLimiter(defaultMinimumInterval: 5)` in BLEService.swift.
    /// Original: 5 s.
    static let bleCentralLogRateLimitSeconds: TimeInterval = 5
}
