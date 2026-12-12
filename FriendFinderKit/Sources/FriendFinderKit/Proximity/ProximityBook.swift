import Foundation

/// Everything the engine knows about who is next to this phone over Bluetooth: which link
/// belongs to which friend (`DirectLinkMap`) and the signal of each link
/// (`ProximityEstimator`). Pure value type; the engine owns one and touches it on its queue.
///
/// A friend's proximity is the one of the live link of that friend that has a fresh estimate,
/// the freshest first. A friend may have two links (one per Bluetooth role), but only the link
/// where this phone is the central has readings; the other one has none and is skipped.
struct ProximityBook: Sendable, Equatable {
    /// Most link signals kept; one is dropped when its link closes and by `prune`.
    static let capacity = 32

    /// What the friends stream shows of a proximity: it is republished when this changes.
    struct Key: Sendable, Equatable {
        let band: ProximityBand
        let roundedMeters: Double

        init(_ proximity: FriendProximity) {
            band = proximity.band
            roundedMeters = proximity.roundedEstimateMeters
        }
    }

    private let config: ProximityConfig
    private var links = DirectLinkMap()
    private var signals: [LinkID: ProximityEstimator] = [:]

    init(config: ProximityConfig = .standard) {
        self.config = config
    }

    /// A frame of `friend` arrived on `link` with zero hops. Only the engine calls this, and only
    /// for such frames: a relayed frame must never create or refresh the mapping.
    mutating func noteDirect(friend: FriendID, on link: LinkID, at now: Date) {
        links.note(friend: friend, on: link, at: now)
    }

    /// A signal strength reading of `link`.
    mutating func addReading(rssi: Int, on link: LinkID, at: Date) {
        if signals[link] == nil, signals.count >= Self.capacity {
            let oldest = signals.min { ($0.value.lastReadingAt ?? .distantPast, $0.key.rawValue) < ($1.value.lastReadingAt ?? .distantPast, $1.key.rawValue) }?.key
            if let oldest { signals.removeValue(forKey: oldest) }
        }
        signals[link, default: ProximityEstimator(config: config)].add(rssi: rssi, at: at)
    }

    /// The link closed: its mapping and its readings go.
    mutating func linkClosed(_ link: LinkID) {
        links.remove(link: link)
        signals.removeValue(forKey: link)
    }

    mutating func removeAll() {
        links.removeAll()
        signals.removeAll()
    }

    /// Forgets mappings older than 30 s and signals without a reading in the last 30 s.
    mutating func prune(now: Date) {
        links.prune(now: now)
        signals = signals.filter { entry in
            guard let last = entry.value.lastReadingAt else { return false }
            let age = now.timeIntervalSince(last)
            return age >= 0 && age <= DirectLinkMap.lifetime
        }
    }

    /// The proximity of `friend` at `now`; nil when the friend is not heard directly on a
    /// link with a fresh signal reading.
    func proximity(of friend: FriendID, now: Date) -> FriendProximity? {
        links.links(of: friend, now: now)
            .compactMap { signals[$0]?.proximity(at: now) }
            .max { $0.updatedAt < $1.updatedAt }
    }

    /// The proximity of every friend that has one.
    func proximities(now: Date) -> [FriendID: FriendProximity] {
        var result: [FriendID: FriendProximity] = [:]
        for friend in links.friends(now: now) {
            if let proximity = proximity(of: friend, now: now) {
                result[friend] = proximity
            }
        }
        return result
    }

    /// The links to read often: the live links of friends.
    func priorityLinks(now: Date) -> Set<LinkID> {
        links.liveLinks(now: now)
    }

    /// Whether `friend` is heard directly right now (a live link), with or without a signal.
    func isHeardDirectly(_ friend: FriendID, now: Date) -> Bool {
        !links.links(of: friend, now: now).isEmpty
    }
}
