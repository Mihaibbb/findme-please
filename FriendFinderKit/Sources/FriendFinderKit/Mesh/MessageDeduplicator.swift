// Adapted from Bitchat (Unlicense): bitchat/Utils/MessageDeduplicator.swift @ 669d5ea
//
// Changes: time comes from an injected `WallClock` instead of
// `CFAbsoluteTimeGetCurrent()` (same reference date), the default limits come
// from `MeshConfig`, and the class is declared `Sendable` (all state is behind
// the lock).

import Foundation
import os

// MARK: - Message Deduplicator (shared)

/// Thread-safe deduplicator with bounded eviction and time-based expiry.
final class MessageDeduplicator: Sendable {
    private let cacheLock: OSAllocatedUnfairLock<BoundedCache<String, Void>>
    private let clock: WallClock

    /// Initialize with default config from MeshConfig
    convenience init(clock: WallClock = SystemWallClock()) {
        self.init(
            maxAge: MeshConfig.standard.dedupMaxAge,
            maxCount: MeshConfig.standard.dedupMaxCount,
            clock: clock
        )
    }

    init(maxAge: TimeInterval, maxCount: Int, clock: WallClock = SystemWallClock()) {
        self.cacheLock = OSAllocatedUnfairLock(
            initialState: BoundedCache(capacity: max(1, maxCount), ttl: maxAge)
        )
        self.clock = clock
    }

    private var nowSeconds: TimeInterval {
        clock.now().timeIntervalSinceReferenceDate
    }

    /// Check if message is duplicate and add if not.
    /// - Parameter id: The message identifier to check.
    /// - Returns: `true` if the message was already seen, `false` otherwise.
    func isDuplicate(_ id: String) -> Bool {
        let now = nowSeconds
        return cacheLock.withLock { cache in
            cache.containsOrInsert(id, value: (), nowSeconds: now)
        }
    }

    /// Add an ID without checking (for frames this phone sends)
    func markProcessed(_ id: String) {
        let now = nowSeconds
        cacheLock.withLock { cache in
            _ = cache.containsOrInsert(id, value: (), nowSeconds: now)
        }
    }

    /// Check if ID exists without adding
    func contains(_ id: String) -> Bool {
        let now = nowSeconds
        return cacheLock.withLock { cache in
            cache.contains(id, nowSeconds: now)
        }
    }

    /// Clear all entries
    func reset() {
        cacheLock.withLock { cache in
            cache.removeAll(keepingCapacity: true)
        }
    }

    /// Periodic cleanup of expired entries and memory optimization.
    func cleanup() {
        let now = nowSeconds
        cacheLock.withLock { cache in
            cache.pruneExpiredFast(nowSeconds: now)
            cache.shrinkIfOversized()
        }
    }
}
