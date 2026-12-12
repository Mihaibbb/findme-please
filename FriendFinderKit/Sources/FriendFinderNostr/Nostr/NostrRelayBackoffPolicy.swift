// Adapted from Bitchat (Unlicense): bitchat/Nostr/NostrRelayBackoffPolicy.swift @ 669d5ea
// Changes: the Tor variants (`viaTor`) are removed, connections are always direct;
// constants come from NostrRelayConfig.

import Foundation

/// Pure failure classification, cooldown decay, and jittered exponential
/// backoff calculations for Nostr relay WebSocket connections.
struct NostrRelayBackoffPolicy: Sendable {
    let initialBackoffInterval: TimeInterval
    let maxBackoffInterval: TimeInterval
    let backoffMultiplier: Double
    let maxReconnectAttempts: Int
    let jitterRatio: Double
    let failureCooldownSeconds: TimeInterval

    static let `default` = NostrRelayBackoffPolicy(
        initialBackoffInterval: NostrRelayConfig.relayInitialBackoffSeconds,
        maxBackoffInterval: NostrRelayConfig.relayMaxBackoffSeconds,
        backoffMultiplier: NostrRelayConfig.relayBackoffMultiplier,
        maxReconnectAttempts: NostrRelayConfig.relayMaxReconnectAttempts,
        jitterRatio: NostrRelayConfig.relayBackoffJitterRatio,
        failureCooldownSeconds: NostrRelayConfig.relayFailureCooldownSeconds
    )

    /// DNS resolution errors and `NSURLErrorBadServerResponse` (-1011) are
    /// treated as permanent until cooldown elapses.
    func isPermanentDisconnectError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCannotFindHost {
            return true
        }
        let description = error.localizedDescription.lowercased()
        if description.contains("hostname could not be found") || description.contains("dns") {
            return true
        }
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorBadServerResponse
    }

    /// Whether a relay is currently suppressed from automatic connection.
    /// Failures decay after `failureCooldownSeconds` so transient outages
    /// never permanently blacklist a relay for the lifetime of the process.
    func isPermanentlyFailed(
        reconnectAttempts: Int,
        lastError: Error?,
        lastDisconnectedAt: Date?,
        now: Date
    ) -> Bool {
        if let lastDisconnectedAt,
           now.timeIntervalSince(lastDisconnectedAt) >= failureCooldownSeconds {
            return false
        }
        if reconnectAttempts >= maxReconnectAttempts {
            return true
        }
        if let ns = lastError as NSError?, ns.domain == NSURLErrorDomain {
            if ns.code == NSURLErrorCannotFindHost {
                return true
            }
            if ns.code == NSURLErrorBadServerResponse {
                return true
            }
        }
        return false
    }

    /// Computes `(baseInterval, jitteredInterval)` for the 1-based `attempt`.
    /// `jitterUnit` is in `0.0...1.0`.
    func backoffInterval(forAttempt attempt: Int, jitterUnit: Double) -> (base: TimeInterval, jittered: TimeInterval) {
        let exponent = max(0, attempt - 1)
        let base = min(
            initialBackoffInterval * pow(backoffMultiplier, Double(exponent)),
            maxBackoffInterval
        )
        let factor = 1.0 + (jitterUnit * 2.0 - 1.0) * jitterRatio
        return (base, base * factor)
    }
}
