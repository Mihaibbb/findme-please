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

    /// Takes one token if available.
    mutating func take(now: Date) -> Bool {
        let elapsed = now.timeIntervalSince(lastRefill)
        if elapsed > 0 {
            tokens = min(burst, tokens + elapsed * ratePerSecond)
            lastRefill = now
        } else if elapsed < 0 {
            // The wall clock went back: restart the refill from here, keep the tokens.
            lastRefill = now
        }
        guard tokens >= 1 else { return false }
        tokens -= 1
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
