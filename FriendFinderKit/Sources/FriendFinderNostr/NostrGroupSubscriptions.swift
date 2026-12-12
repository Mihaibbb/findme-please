import Foundation
import FriendFinderKit

/// The packets of the groups this phone fetches, each kept current by one live
/// relay subscription.
///
/// A subscription opens on the first fetch for a group tag. Packets are verified,
/// deduplicated by event id and dropped once older than `retention`. At most
/// `maxSubscriptions` groups are subscribed; the least recently fetched is closed.
actor NostrGroupSubscriptions {
    static let maxSubscriptions = 8

    private struct Packet {
        let createdAt: Int
        let data: Data
    }

    private struct Entry {
        let subscriptionId: String
        let tagHex: String
        var packets: [String: Packet] = [:]
        var isReady = false
        var waiters: [CheckedContinuation<Void, Never>] = []
        var readyTimer: NostrScheduledAction?
        var lastFetch: UInt64
    }

    private let pool: NostrRelayPool
    private let scheduler: NostrScheduler
    private let eventKind: Int
    private let retention: TimeInterval
    private let firstFetchTimeout: TimeInterval

    private var entries: [GroupTag: Entry] = [:]
    private var fetchCounter: UInt64 = 0

    init(
        pool: NostrRelayPool,
        scheduler: NostrScheduler,
        eventKind: Int,
        retention: TimeInterval,
        firstFetchTimeout: TimeInterval
    ) {
        self.pool = pool
        self.scheduler = scheduler
        self.eventKind = eventKind
        self.retention = retention
        self.firstFetchTimeout = firstFetchTimeout
    }

    /// The buffered packets of `group` created at or after `since`, oldest first.
    /// The first fetch for a group waits for one relay's end of stored events,
    /// or `firstFetchTimeout`, whichever comes first.
    func fetch(group: GroupTag, since: Date) async -> [Data] {
        prune()
        fetchCounter += 1

        if var entry = entries[group] {
            entry.lastFetch = fetchCounter
            entries[group] = entry
            await pool.connectIdleRelays()
        } else {
            await open(group: group, since: since)
        }

        if let entry = entries[group], !entry.isReady {
            await withCheckedContinuation { continuation in
                if entries[group]?.isReady == false {
                    entries[group]?.waiters.append(continuation)
                } else {
                    continuation.resume()
                }
            }
        }

        let sinceSeconds = Int(since.timeIntervalSince1970.rounded(.down))
        let packets = entries[group]?.packets ?? [:]
        return packets.values
            .filter { $0.createdAt >= sinceSeconds }
            .sorted { $0.createdAt < $1.createdAt }
            .map(\.data)
    }

    /// Closes every subscription and forgets every packet; waiting fetches return what they have.
    func shutdown() {
        for group in Array(entries.keys) {
            if let entry = entries.removeValue(forKey: group) {
                finish(entry)
            }
        }
    }

    // MARK: - Subscriptions

    private func open(group: GroupTag, since: Date) async {
        let subscriptionId = "ff-" + Data((0..<8).map { _ in UInt8.random(in: 0...255) }).hexEncodedString()
        let tagHex = group.hexString
        var entry = Entry(subscriptionId: subscriptionId, tagHex: tagHex, lastFetch: fetchCounter)
        entry.readyTimer = scheduler.schedule(after: firstFetchTimeout) { [weak self] in
            await self?.markReady(group: group, subscriptionId: subscriptionId)
        }
        entries[group] = entry

        let evicted = evictLeastRecentlyFetched(keeping: group)

        let oldest = Int((scheduler.now().timeIntervalSince1970 - retention).rounded(.down))
        let sinceSeconds = max(Int(since.timeIntervalSince1970.rounded(.down)), oldest)
        let filter = NostrFilter.groupDrops(kind: eventKind, tagHex: tagHex, since: sinceSeconds)
        let handlers = NostrSubscriptionHandlers(
            onEvent: { [weak self] event, _ in
                await self?.accept(event, group: group, subscriptionId: subscriptionId) ?? false
            },
            onEOSE: { [weak self] _ in
                await self?.markReady(group: group, subscriptionId: subscriptionId)
            }
        )
        for id in evicted {
            await pool.unsubscribe(id: id)
        }
        NostrLog.transport.debug("Subscribing to a group (\(self.entries.count, privacy: .public) open)")
        await pool.subscribe(id: subscriptionId, filter: filter, handlers: handlers)
    }

    /// Removes the least recently fetched groups beyond the limit; returns their subscription ids.
    private func evictLeastRecentlyFetched(keeping group: GroupTag) -> [String] {
        var evicted: [String] = []
        while entries.count > Self.maxSubscriptions {
            guard let oldest = entries
                .filter({ $0.key != group })
                .min(by: { $0.value.lastFetch < $1.value.lastFetch }),
                let entry = entries.removeValue(forKey: oldest.key) else { break }
            finish(entry)
            evicted.append(entry.subscriptionId)
        }
        return evicted
    }

    private func finish(_ entry: Entry) {
        entry.readyTimer?.cancel()
        for waiter in entry.waiters {
            waiter.resume()
        }
    }

    private func markReady(group: GroupTag, subscriptionId: String) {
        guard var entry = entries[group], entry.subscriptionId == subscriptionId, !entry.isReady else { return }
        entry.isReady = true
        entry.readyTimer?.cancel()
        entry.readyTimer = nil
        let waiters = entry.waiters
        entry.waiters = []
        entries[group] = entry
        for waiter in waiters {
            waiter.resume()
        }
    }

    // MARK: - Inbound packets

    /// Keeps a verified event if it is a well-formed, unexpired packet of `group`.
    private func accept(_ event: NostrEvent, group: GroupTag, subscriptionId: String) -> Bool {
        guard var entry = entries[group], entry.subscriptionId == subscriptionId else { return false }
        if entry.packets[event.id] != nil {
            return true // the same event from another relay
        }
        guard event.kind == eventKind,
              event.tags.contains(where: { $0.count >= 2 && $0[0] == "x" && $0[1] == entry.tagHex }) else {
            NostrLog.transport.info("Dropped an event of kind \(event.kind, privacy: .public): not for this group")
            return false
        }
        let now = scheduler.now().timeIntervalSince1970
        guard Double(event.created_at) >= now - retention, !isExpired(event, now: now) else {
            return false
        }
        guard event.content.utf8.count <= 4 * ((NostrRelayConfig.maxPacketBytes + 2) / 3),
              let data = Data(base64Encoded: event.content),
              data.count <= NostrRelayConfig.maxPacketBytes else {
            NostrLog.transport.info("Dropped an event: content is not a packet")
            return false
        }
        entry.packets[event.id] = Packet(createdAt: event.created_at, data: data)
        entries[group] = entry
        return true
    }

    /// NIP-40: an event whose `expiration` has passed is no longer valid.
    private func isExpired(_ event: NostrEvent, now: TimeInterval) -> Bool {
        guard let tag = event.tags.first(where: { $0.count >= 2 && $0[0] == "expiration" }),
              let expiration = Int(tag[1]) else { return false }
        return Double(expiration) <= now
    }

    private func prune() {
        let oldest = Int((scheduler.now().timeIntervalSince1970 - retention).rounded(.up))
        for (group, entry) in entries {
            let kept = entry.packets.filter { $0.value.createdAt >= oldest }
            if kept.count != entry.packets.count {
                entries[group]?.packets = kept
            }
        }
    }
}
