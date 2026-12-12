// Adapted from Bitchat (Unlicense): bitchat/Services/TransportConfig.swift @ 669d5ea
// Changes: only the Nostr constants this library uses, plus our own inbound limits
// (marked "ours"), which are much tighter because a packet is about 100 bytes.

import Foundation

enum NostrRelayConfig {
    // Relay backoff (Bitchat values).
    static let relayInitialBackoffSeconds: TimeInterval = 1.0
    static let relayMaxBackoffSeconds: TimeInterval = 300.0
    static let relayBackoffMultiplier: Double = 2.0
    static let relayMaxReconnectAttempts: Int = 10
    static let relayBackoffJitterRatio: Double = 0.2
    static let relayFailureCooldownSeconds: TimeInterval = 600.0

    // Inbound event shape bounds (Bitchat values).
    static let maxEventTags: Int = 64
    static let maxEventTagValues: Int = 16
    static let maxEventTagValueBytes: Int = 1024

    /// Ours: largest frame URLSession will buffer; a larger one fails the receive.
    static let maxInboundFrameBytes: Int = 64 * 1024
    /// Ours: an `EVENT` frame above this is dropped before it is parsed further.
    static let maxInboundEventFrameBytes: Int = 2 * 1024
    /// Ours: a decoded event content above this is dropped.
    static let maxPacketBytes: Int = 256
    /// Ours: after a reconnect, subscriptions ask again from the newest event seen minus this.
    static let resubscribeOverlapSeconds: Int = 5
    /// Ours: longest relay-supplied string kept for logs and diagnostics.
    static let maxReasonLength: Int = 200
}
