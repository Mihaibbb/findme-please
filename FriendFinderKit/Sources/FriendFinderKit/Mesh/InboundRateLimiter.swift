import Foundation

/// A token bucket: starts full at `burst`, refills at `ratePerSecond`, one token per frame.
/// Not from Bitchat: we relay unsigned frames, so each link gets a cap (docs/PLAN.md D6).
struct TokenBucket {
    let ratePerSecond: Double
    let burst: Double
    private(set) var tokens: Double
    private var lastRefill: Date

    init(ratePerSecond: Double, burst: Double, now: Date) {
        self.ratePerSecond = ratePerSecond
        self.burst = burst
        self.tokens = burst
        self.lastRefill = now
    }

    /// Adds the tokens earned since the last refill.
    mutating func refill(now: Date) {
        let elapsed = now.timeIntervalSince(lastRefill)
        if elapsed > 0 {
            tokens = min(burst, tokens + elapsed * ratePerSecond)
            lastRefill = now
        } else if elapsed < 0 {
            // The wall clock went back: restart the refill from here, keep the tokens.
            lastRefill = now
        }
    }

    /// Whether a token is available. Call `refill(now:)` first.
    var hasToken: Bool {
        tokens >= 1
    }

    /// Spends one token. Call only when `hasToken`.
    mutating func spend() {
        tokens -= 1
    }

    /// Takes one token if available.
    mutating func take(now: Date) -> Bool {
        refill(now: now)
        guard hasToken else { return false }
        spend()
        return true
    }
}

/// One `TokenBucket` per link.
struct InboundRateLimiter {
    let ratePerSecond: Double
    let burst: Double
    private var buckets: [LinkID: TokenBucket] = [:]

    init(ratePerSecond: Double, burst: Double) {
        self.ratePerSecond = ratePerSecond
        self.burst = burst
    }

    /// `true` if a frame from `link` may be processed now.
    mutating func allow(_ link: LinkID, now: Date) -> Bool {
        var bucket = buckets[link] ?? TokenBucket(ratePerSecond: ratePerSecond, burst: burst, now: now)
        let allowed = bucket.take(now: now)
        buckets[link] = bucket
        return allowed
    }

    mutating func remove(_ link: LinkID) {
        buckets.removeValue(forKey: link)
    }

    mutating func removeAll() {
        buckets.removeAll()
    }
}

/// How many accepted frames this phone relays: one bucket per ingress link and
/// one per originating sender. A relay spends a token from both, or from neither.
/// Not from Bitchat (see `MeshConfig`). Sender buckets live in a bounded table
/// that evicts the least recently used sender.
struct RelayBudget {
    private let config: MeshConfig
    private var linkBuckets: [LinkID: TokenBucket] = [:]
    private var senderBuckets: BoundedCache<SessionID, TokenBucket>

    init(config: MeshConfig) {
        self.config = config
        self.senderBuckets = BoundedCache(capacity: max(1, config.maxRelaySendersTracked))
    }

    /// `true`, and both tokens spent, if a frame from `sender` heard on `link` may be relayed now.
    mutating func allow(link: LinkID, sender: SessionID, now: Date) -> Bool {
        var linkBucket = linkBuckets[link] ?? TokenBucket(
            ratePerSecond: config.relayFramesPerSecondPerLink,
            burst: config.relayBurstPerLink,
            now: now
        )
        var senderBucket = senderBuckets.value(for: sender, nowSeconds: nil) ?? TokenBucket(
            ratePerSecond: config.relayFramesPerSecondPerSender,
            burst: config.relayBurstPerSender,
            now: now
        )
        linkBucket.refill(now: now)
        senderBucket.refill(now: now)
        let allowed = linkBucket.hasToken && senderBucket.hasToken
        if allowed {
            linkBucket.spend()
            senderBucket.spend()
        }
        linkBuckets[link] = linkBucket
        senderBuckets.set(sender, value: senderBucket)
        return allowed
    }

    mutating func remove(_ link: LinkID) {
        linkBuckets.removeValue(forKey: link)
    }

    mutating func removeAll() {
        linkBuckets.removeAll()
        senderBuckets.removeAll()
    }

    /// Senders currently tracked, at most `MeshConfig.maxRelaySendersTracked`.
    var trackedSenderCount: Int {
        senderBuckets.count
    }
}
