import Foundation

/// The rate rules for frames this phone uploads as a bridge (docs/DECISIONS.md 15: Bluetooth
/// to internet only). Pure apart from the tables it keeps; the courier asks it after the
/// dedup check. Every table is bounded.
struct BridgePolicy {
    enum Decision: Equatable, Sendable {
        case allow
        /// A position frame from a sender bridged less than `bridgePositionMinInterval` ago.
        case senderTooSoon
        /// The global or the per-group token bucket is empty.
        case overBudget
    }

    private let config: InternetCourierConfig
    private var globalBucket: TokenBucket?
    private var groupBuckets: BoundedCache<GroupTag, TokenBucket>
    private var lastPositionBySender: BoundedCache<SessionID, Date>

    init(config: InternetCourierConfig) {
        self.config = config
        self.groupBuckets = BoundedCache(capacity: max(1, config.maxBridgeGroupsTracked))
        self.lastPositionBySender = BoundedCache(capacity: max(1, config.maxBridgeSendersTracked))
    }

    /// Whether `frame`, of group `tag`, may be uploaded now. On `.allow` the tokens are
    /// spent and, for a position, the sender's time is recorded; otherwise nothing changes.
    mutating func admit(_ frame: MeshFrame, tag: GroupTag, now: Date) -> Decision {
        let sender = frame.header.senderID
        let isPosition = frame.header.type == .position
        if isPosition, let last = lastPositionBySender.value(for: sender, nowSeconds: nil) {
            let elapsed = now.timeIntervalSince(last)
            // A negative interval means the wall clock went back: let the frame through.
            if elapsed >= 0, elapsed < config.bridgePositionMinInterval {
                return .senderTooSoon
            }
        }

        var global = globalBucket ?? TokenBucket(
            ratePerSecond: config.bridgeRatePerSecond,
            burst: config.bridgeBurst,
            now: now
        )
        var group = groupBuckets.value(for: tag, nowSeconds: nil) ?? TokenBucket(
            ratePerSecond: config.bridgeRatePerGroupPerSecond,
            burst: config.bridgeBurstPerGroup,
            now: now
        )
        global.refill(now: now)
        group.refill(now: now)
        let allowed = global.hasToken && group.hasToken
        if allowed {
            global.spend()
            group.spend()
            if isPosition {
                lastPositionBySender.set(sender, value: now)
            }
        }
        globalBucket = global
        groupBuckets.set(tag, value: group)
        return allowed ? .allow : .overBudget
    }

    mutating func removeAll() {
        globalBucket = nil
        groupBuckets.removeAll()
        lastPositionBySender.removeAll()
    }

    /// Group buckets currently tracked, at most `maxBridgeGroupsTracked`.
    var trackedGroupCount: Int { groupBuckets.count }

    /// Senders currently tracked, at most `maxBridgeSendersTracked`.
    var trackedSenderCount: Int { lastPositionBySender.count }
}
