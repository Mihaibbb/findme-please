// Adapted from Bitchat (Unlicense): bitchat/Utils/MessageDeduplicator.swift @ 669d5ea
//
// Changes: time comes from an injected `WallClock` instead of
// `CFAbsoluteTimeGetCurrent()` (same reference date), the limits come from
// `MeshConfig`, the class is declared `Sendable` (all state is behind the
// lock), keys are `MeshMessageID` instead of `String`, and the members this
// package never calls (`cleanup`, `reset`, the convenience init) are removed.

import Foundation
import os

// MARK: - Message Deduplicator (shared)

/// Thread-safe deduplicator with bounded eviction and time-based expiry.
final class MessageDeduplicator: Sendable {
    private let cacheLock: OSAllocatedUnfairLock<BoundedCache<MeshMessageID, Void>>
    private let clock: WallClock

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
    func isDuplicate(_ id: MeshMessageID) -> Bool {
        let now = nowSeconds
        return cacheLock.withLock { cache in
            cache.containsOrInsert(id, value: (), nowSeconds: now)
        }
    }

    /// Add an ID without checking (for frames this phone sends)
    func markProcessed(_ id: MeshMessageID) {
        let now = nowSeconds
        cacheLock.withLock { cache in
            _ = cache.containsOrInsert(id, value: (), nowSeconds: now)
        }
    }

    /// Check if ID exists without adding
    func contains(_ id: MeshMessageID) -> Bool {
        let now = nowSeconds
        return cacheLock.withLock { cache in
            cache.contains(id, nowSeconds: now)
        }
    }
}
