import Foundation

/// Constants read by the Bluetooth helpers. Names and original values come from
/// Bitchat's `TransportConfig` (bitchat/Services/TransportConfig.swift @ 669d5ea).
enum BLEConfig {
    // MARK: Connection scheduling

    /// Bitchat: `bleMaxCentralLinks`. Original: 6.
    static let bleMaxCentralLinks: Int = 6
    /// Bitchat: `bleConnectRateLimitInterval`. Original: 0.5 s.
    static let bleConnectRateLimitInterval: TimeInterval = 0.5
    /// Bitchat: `bleConnectionCandidatesMax`. Original: 100.
    static let bleConnectionCandidatesMax: Int = 100

    // MARK: RSSI thresholds (dBm)

    /// Bitchat: `bleDynamicRSSIThresholdDefault`. Original: -90.
    /// Demo value. Bitchat: -90. A weak link at 20 m through a body must still connect.
    static let bleDynamicRSSIThresholdDefault: Int = -100
    /// Bitchat: `bleRSSIIsolatedBase`. Original: -95.
    /// Demo value. Bitchat: -95.
    static let bleRSSIIsolatedBase: Int = -100
    /// Bitchat: `bleRSSIIsolatedRelaxed`. Original: -100.
    /// Demo value. Bitchat: -100 (unchanged; already not above the default).
    static let bleRSSIIsolatedRelaxed: Int = -100
    /// Bitchat: `bleRSSIConnectedThreshold`. Original: -85.
    static let bleRSSIConnectedThreshold: Int = -85
    /// Bitchat: `bleIsolationRelaxThresholdSeconds`. Original: 30 s.
    static let bleIsolationRelaxThresholdSeconds: TimeInterval = 30

    // MARK: Weak links, timeouts and disconnects

    /// Bitchat: `bleWeakLinkCooldownSeconds`. Original: 30 s.
    /// Demo value. Bitchat: 30 s.
    static let bleWeakLinkCooldownSeconds: TimeInterval = 5
    /// Bitchat: `bleWeakLinkRSSICutoff`. Original: -90.
    static let bleWeakLinkRSSICutoff: Int = -90
    /// Bitchat: `bleTimeoutDiscoveryIgnoreSeconds`. Original: 15 s.
    /// Demo value. Bitchat: 15 s.
    static let bleTimeoutDiscoveryIgnoreSeconds: TimeInterval = 3
    /// Bitchat: `bleDisconnectDiscoveryIgnoreSeconds`. Original: 3 s.
    /// Demo value. Bitchat: 3 s. A link dropped at range edge must come back
    /// well inside the 10 s budget; also delays the background re-arm.
    static let bleDisconnectDiscoveryIgnoreSeconds: TimeInterval = 1
    /// Bitchat: `bleRedundantLinkCooldownSeconds`. Original: 30 s.
    static let bleRedundantLinkCooldownSeconds: TimeInterval = 30
}
