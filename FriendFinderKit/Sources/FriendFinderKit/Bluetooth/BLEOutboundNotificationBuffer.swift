// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEOutboundNotificationBuffer.swift @ 669d5ea
//
// Changes from Bitchat: a full buffer drops its OLDEST notification to take the
// new one (Bitchat refused the new one and the caller retried it for up to
// about 81 s). Each notification records when it was queued, and `drain`
// drops those older than a maximum age instead of sending them late.
import Foundation

struct BLEPendingNotification<Target> {
    let data: Data
    let targets: [Target]?
    /// When the notification was queued; `drain` drops it once it is too old.
    var enqueuedAt: Date = .distantPast
}

struct BLEOutboundNotificationBuffer<Target> {
    enum EnqueueResult: Equatable {
        case enqueued(count: Int)
        /// The buffer was full: the oldest notification was dropped to make room.
        case enqueuedDroppingOldest(count: Int)
    }

    struct DrainResult: Equatable {
        var sent: Int
        /// Notifications dropped unsent because they were older than the maximum age.
        var expired: Int
    }

    private var notifications: [BLEPendingNotification<Target>] = []
    private var head: Int = 0

    var count: Int {
        notifications.count &- head
    }

    var isEmpty: Bool {
        head >= notifications.count
    }

    private mutating func compactIfNeeded() {
        guard head > 0 else { return }
        if head >= notifications.count {
            notifications.removeAll(keepingCapacity: true)
            head = 0
        } else if head >= 32 && head &* 2 >= notifications.count {
            notifications.removeFirst(head)
            head = 0
        }
    }

    mutating func removeAll() {
        notifications.removeAll()
        head = 0
    }

    mutating func enqueue(
        data: Data,
        targets: [Target]?,
        capCount: Int,
        now: Date = Date()
    ) -> EnqueueResult {
        var droppedOldest = false
        while count >= max(1, capCount) {
            head &+= 1
            droppedOldest = true
        }
        compactIfNeeded()
        notifications.append(BLEPendingNotification(data: data, targets: targets, enqueuedAt: now))
        return droppedOldest ? .enqueuedDroppingOldest(count: count) : .enqueued(count: count)
    }

    /// Pops and delivers pending notifications from `head` in O(sent) without
    /// copying/prepending the unsent tail when CoreBluetooth backpressures.
    /// Notifications queued more than `maxAge` before `now` are dropped
    /// instead of sent late.
    @discardableResult
    mutating func drain(
        now: Date = Date(),
        maxAge: TimeInterval = .infinity,
        while send: (BLEPendingNotification<Target>) -> Bool
    ) -> DrainResult {
        var result = DrainResult(sent: 0, expired: 0)
        while head < notifications.count {
            let item = notifications[head]
            if now.timeIntervalSince(item.enqueuedAt) > maxAge {
                head &+= 1
                result.expired &+= 1
                continue
            }
            guard send(item) else { break }
            head &+= 1
            result.sent &+= 1
        }
        compactIfNeeded()
        return result
    }

    mutating func takeAll() -> [BLEPendingNotification<Target>] {
        guard !isEmpty else { return [] }
        let pending = head == 0 ? notifications : Array(notifications[head...])
        notifications.removeAll(keepingCapacity: true)
        head = 0
        return pending
    }

    mutating func prepend(_ pending: [BLEPendingNotification<Target>]) {
        guard !pending.isEmpty else { return }
        if head > 0 {
            notifications.removeFirst(head)
            head = 0
        }
        notifications.insert(contentsOf: pending, at: 0)
    }

    /// Removes a disconnected target from target-specific retries. Broadcast
    /// entries (`targets == nil`) remain valid for the surviving subscriber
    /// set; an entry with no targets left is discarded entirely.
    mutating func removeTarget(where matches: (Target) -> Bool) {
        guard !isEmpty else { return }
        notifications = notifications[head...].compactMap { notification in
            guard let targets = notification.targets else { return notification }
            let remaining = targets.filter { !matches($0) }
            guard !remaining.isEmpty else { return nil }
            return BLEPendingNotification(data: notification.data, targets: remaining, enqueuedAt: notification.enqueuedAt)
        }
        head = 0
    }
}
