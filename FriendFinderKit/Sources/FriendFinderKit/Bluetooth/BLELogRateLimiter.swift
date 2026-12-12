// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLELogRateLimiter.swift @ 669d5ea
import Foundation

final class BLELogRateLimiter: @unchecked Sendable {
    private static let maxTrackedKeys = 256
    private let defaultMinimumInterval: TimeInterval
    private let lock = NSLock()
    // Stand-in for Bitchat's `BoundedCache`: a plain dictionary that evicts the
    // key with the oldest log time once `maxTrackedKeys` is exceeded.
    private var lastLogTimeByKey: [String: Date] = [:]

    init(defaultMinimumInterval: TimeInterval) {
        self.defaultMinimumInterval = defaultMinimumInterval
    }

    func shouldLog(
        key: String,
        now: Date = Date(),
        minimumInterval: TimeInterval? = nil
    ) -> Bool {
        lock.withLock {
            let interval = minimumInterval ?? defaultMinimumInterval
            if let lastLogTime = lastLogTimeByKey[key],
               now.timeIntervalSince(lastLogTime) < interval {
                return false
            }
            lastLogTimeByKey[key] = now
            if lastLogTimeByKey.count > Self.maxTrackedKeys,
               let oldest = lastLogTimeByKey.min(by: { $0.value < $1.value })?.key {
                lastLogTimeByKey.removeValue(forKey: oldest)
            }
            return true
        }
    }
}
