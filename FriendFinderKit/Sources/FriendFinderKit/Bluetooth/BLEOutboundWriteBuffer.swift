// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEOutboundWriteBuffer.swift @ 669d5ea
//
// Changes from Bitchat: over the cap, the OLDEST item of the lowest priority
// present is dropped (Bitchat dropped the tail, which for equal priorities is
// the frame just offered, so a full queue kept stale positions and refused the
// newest). Each item records when it was queued, and `drain` skips items older
// than a maximum age instead of sending them late.
import Foundation

// Bitchat's `fileTransfer` priority (chat file transfers) is removed; `low` is the lowest level.
struct BLEOutboundWritePriority: Comparable {
    let level: Int
    let suborder: Int

    static let high = BLEOutboundWritePriority(level: 0, suborder: 0)

    static func fragment(totalFragments: Int) -> BLEOutboundWritePriority {
        BLEOutboundWritePriority(level: 1, suborder: max(1, min(totalFragments, Int(UInt16.max))))
    }

    static let low = BLEOutboundWritePriority(level: 2, suborder: Int.max)

    static func < (lhs: BLEOutboundWritePriority, rhs: BLEOutboundWritePriority) -> Bool {
        if lhs.level != rhs.level { return lhs.level < rhs.level }
        return lhs.suborder < rhs.suborder
    }
}

struct BLEPendingWrite {
    let priority: BLEOutboundWritePriority
    let data: Data
    /// When the write was queued; `drain` drops it once it is too old.
    var enqueuedAt: Date = .distantPast
}

struct BLEOutboundWriteBuffer {
    enum EnqueueResult {
        case enqueued(trimmedBytes: Int, remainingBytes: Int)
        case oversized(bytes: Int)
    }

    private struct PeripheralWriteQueue {
        var items: [BLEPendingWrite] = []
        var head: Int = 0
        var totalBytes: Int = 0

        var isEmpty: Bool { head >= items.count }

        mutating func compactIfNeeded() {
            guard head > 0 else { return }
            if head >= items.count {
                items.removeAll(keepingCapacity: true)
                head = 0
            } else if head >= 32 && head &* 2 >= items.count {
                items.removeFirst(head)
                head = 0
            }
        }
    }

    private var queuesByPeripheralID: [String: PeripheralWriteQueue] = [:]

    var isEmpty: Bool {
        queuesByPeripheralID.isEmpty
    }

    var peripheralIDs: [String] {
        Array(queuesByPeripheralID.keys)
    }

    mutating func removeAll() {
        queuesByPeripheralID.removeAll()
    }

    mutating func enqueue(
        data: Data,
        for peripheralID: String,
        priority: BLEOutboundWritePriority,
        capBytes: Int,
        now: Date = Date()
    ) -> EnqueueResult {
        enqueueReportingAcceptance(
            data: data,
            for: peripheralID,
            priority: priority,
            capBytes: capBytes,
            now: now
        ).result
    }

    /// Enqueues while also reporting whether the newly offered write survived
    /// priority trimming, and how many queued writes were trimmed to make
    /// room. `EnqueueResult.enqueued` alone cannot express that: a full queue
    /// may immediately trim the new lowest-priority item.
    mutating func enqueueReportingAcceptance(
        data: Data,
        for peripheralID: String,
        priority: BLEOutboundWritePriority,
        capBytes: Int,
        now: Date = Date()
    ) -> (result: EnqueueResult, accepted: Bool, trimmedCount: Int) {
        guard data.count <= capBytes else {
            return (.oversized(bytes: data.count), false, 0)
        }

        // Pop before mutating so `entry.items` stays uniquely referenced (no COW copy).
        var entry = queuesByPeripheralID.removeValue(forKey: peripheralID) ?? PeripheralWriteQueue()
        let item = BLEPendingWrite(priority: priority, data: data, enqueuedAt: now)

        // Fast path: append when empty or priority >= tail (common case for fragment trains).
        let insertIndex: Int
        if entry.isEmpty || !(item.priority < entry.items[entry.items.count - 1].priority) {
            insertIndex = entry.items.count
            entry.items.append(item)
        } else {
            // Binary search for the first element with `item.priority < elem.priority`
            // preserving FIFO order among equal-priority items.
            var lo = entry.head
            var hi = entry.items.count
            while lo < hi {
                let mid = (lo &+ hi) &>> 1
                if item.priority < entry.items[mid].priority {
                    hi = mid
                } else {
                    lo = mid &+ 1
                }
            }
            insertIndex = lo
            entry.items.insert(item, at: insertIndex)
        }
        entry.totalBytes += data.count

        // Trim the lowest priority present first and, within it, the oldest
        // item: for a queue of equal-priority positions that is the stalest.
        var newItemIndex: Int? = insertIndex
        var trimmedBytes = 0
        var trimmedCount = 0
        while entry.totalBytes > capBytes && !entry.isEmpty {
            let lowest = entry.items[entry.items.count - 1].priority
            guard let victim = entry.items[entry.head...].firstIndex(where: { $0.priority == lowest }) else { break }
            let removed = entry.items.remove(at: victim)
            trimmedBytes += removed.data.count
            trimmedCount += 1
            entry.totalBytes -= removed.data.count
            if let index = newItemIndex {
                if victim == index {
                    newItemIndex = nil
                } else if victim < index {
                    newItemIndex = index - 1
                }
            }
        }
        let accepted = newItemIndex != nil

        if !entry.isEmpty {
            entry.compactIfNeeded()
            queuesByPeripheralID[peripheralID] = entry
        }
        return (.enqueued(trimmedBytes: trimmedBytes, remainingBytes: entry.totalBytes), accepted, trimmedCount)
    }

    struct DrainResult: Equatable {
        var sent: Int
        /// Items dropped unsent because they were older than the maximum age.
        var expired: Int
    }

    /// Drains pending writes in place from `head` in O(sent) without removing
    /// and re-prepending unsent items under backpressure. Items queued more
    /// than `maxAge` before `now` are dropped instead of sent late.
    @discardableResult
    mutating func drain(
        for peripheralID: String,
        now: Date = Date(),
        maxAge: TimeInterval = .infinity,
        while send: (BLEPendingWrite) -> Bool
    ) -> DrainResult {
        guard var entry = queuesByPeripheralID.removeValue(forKey: peripheralID) else {
            return DrainResult(sent: 0, expired: 0)
        }
        var result = DrainResult(sent: 0, expired: 0)
        while entry.head < entry.items.count {
            let item = entry.items[entry.head]
            if now.timeIntervalSince(item.enqueuedAt) > maxAge {
                entry.totalBytes -= item.data.count
                entry.head &+= 1
                result.expired &+= 1
                continue
            }
            guard send(item) else { break }
            entry.totalBytes -= item.data.count
            entry.head &+= 1
            result.sent &+= 1
        }
        if !entry.isEmpty {
            entry.compactIfNeeded()
            queuesByPeripheralID[peripheralID] = entry
        }
        return result
    }

    /// True when nothing is queued for this peripheral.
    func isEmpty(for peripheralID: String) -> Bool {
        queuesByPeripheralID[peripheralID]?.isEmpty ?? true
    }

    mutating func takeAll(for peripheralID: String) -> [BLEPendingWrite] {
        guard let entry = queuesByPeripheralID.removeValue(forKey: peripheralID), !entry.isEmpty else {
            return []
        }
        return entry.head == 0 ? entry.items : Array(entry.items[entry.head...])
    }

    /// Drops link-specific ciphertext when that physical link is gone. Keeping
    /// the dictionary entry would let rotating peripheral UUIDs accumulate a
    /// fresh per-link byte cap indefinitely.
    mutating func discardAll(for peripheralID: String) {
        queuesByPeripheralID[peripheralID] = nil
    }
}
