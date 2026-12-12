import Foundation

/// Which link belongs to which friend: the friend whose frame last arrived on that link with
/// zero hops. Only a frame that nobody relayed may create or refresh an entry, because only
/// then the link's radio signal is the friend's own.
///
/// Trust: group members share one key, so a member (or anybody who replays a frame heard
/// earlier; the ttl is not authenticated) can make this phone map a link to the wrong
/// member. The result is a wrong proximity for that friend for at most `lifetime` seconds,
/// never an exposure of anything.
struct DirectLinkMap: Sendable, Equatable {
    /// An entry not refreshed for this long is forgotten.
    static let lifetime: TimeInterval = 30
    /// Most links kept (a phone has far fewer open at once).
    static let capacity = 32

    private struct Entry: Sendable, Equatable {
        var friend: FriendID
        var at: Date
    }

    private var entries: [LinkID: Entry] = [:]

    /// Notes that a zero-hop frame of `friend` arrived on `link` at `now`.
    mutating func note(friend: FriendID, on link: LinkID, at now: Date) {
        entries[link] = Entry(friend: friend, at: now)
        if entries.count > Self.capacity {
            prune(now: now)
        }
        if entries.count > Self.capacity,
           let oldest = entries.min(by: { ($0.value.at, $0.key.rawValue) < ($1.value.at, $1.key.rawValue) })?.key {
            entries.removeValue(forKey: oldest)
        }
    }

    /// Forgets `link` (it closed).
    mutating func remove(link: LinkID) {
        entries.removeValue(forKey: link)
    }

    mutating func removeAll() {
        entries.removeAll()
    }

    /// Drops the entries older than `lifetime`, and the ones stamped in the future (the clock went back).
    mutating func prune(now: Date) {
        entries = entries.filter { Self.isLive($0.value, now: now) }
    }

    /// The live links of `friend`, freshest first.
    func links(of friend: FriendID, now: Date) -> [LinkID] {
        entries
            .filter { $0.value.friend == friend && Self.isLive($0.value, now: now) }
            .sorted { ($0.value.at, $1.key.rawValue) > ($1.value.at, $0.key.rawValue) }
            .map(\.key)
    }

    /// The friend `link` belongs to, if the entry is live.
    func friend(on link: LinkID, now: Date) -> FriendID? {
        guard let entry = entries[link], Self.isLive(entry, now: now) else { return nil }
        return entry.friend
    }

    /// The friends with at least one live link.
    func friends(now: Date) -> Set<FriendID> {
        Set(entries.values.filter { Self.isLive($0, now: now) }.map(\.friend))
    }

    /// Every live link: the ones whose signal is worth reading often.
    func liveLinks(now: Date) -> Set<LinkID> {
        Set(entries.filter { Self.isLive($0.value, now: now) }.keys)
    }

    private static func isLive(_ entry: Entry, now: Date) -> Bool {
        let age = now.timeIntervalSince(entry.at)
        return age >= 0 && age <= lifetime
    }
}
