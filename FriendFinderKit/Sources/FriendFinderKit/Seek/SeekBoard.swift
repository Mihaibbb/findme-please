import Foundation

/// Timing and limits of `SeekBoard`.
struct SeekConfig: Sendable, Equatable {
    /// While a search runs and has not been seen, "seeking" is sent again this often, so a friend
    /// who was out of range still learns.
    var refreshInterval: TimeInterval = 15
    /// A search stops by itself this long after it started.
    var maxDuration: TimeInterval = 10 * 60
    /// An incoming search disappears this long after its last refresh.
    var incomingLifetime: TimeInterval = 120
    /// An acknowledged search that is refreshed again gets a single "seen" copy in answer, at
    /// most this often: the seeker did not get ours, or was out of range when we sent it.
    var seenReplySpacing: TimeInterval = 10
    /// The copies the engine sends for a start, a stop, an acknowledgement and a timeout.
    var burst = SeekBoard.Burst.standard
    /// How many incoming searches are remembered (visible or not, to count each once).
    var memoryCapacity = 32
    /// An incoming search not refreshed for this long is forgotten altogether.
    var memoryLifetime: TimeInterval = 60 * 60

    static let standard = SeekConfig()
}

/// "Te caută" and "a văzut" for one group, as one phone knows them: the pure state machine behind
/// `SeekState` and `IncomingSeek`.
///
/// Not thread-safe and without a queue, clock or timer: the engine owns it on its queue and
/// passes the time to every method. Methods return the packets to send; the engine seals each
/// one into a group frame (type 0x15) and sends it over Bluetooth and the internet. The engine
/// calls `tick(now:)` about once every few seconds. It never logs a member ID or a nonce.
///
/// One search of this phone's user at a time (`startSeeking` replaces it and tells the old
/// friend). A search sends "seeking" as a burst, then every `refreshInterval` until the friend
/// reports "seen", the user stops it, or `maxDuration` passes. Many members may seek this
/// phone's user at once; each is one `IncomingSeek`, kept while its refreshes arrive. A search
/// is told apart by its nonce: a new nonce is a new search, with a new `received` event, and
/// every (seeker, nonce) pair gives one `received` event however many copies arrive.
///
/// Trust: every member of the group holds the same key, so any member could build a packet in
/// another's name (DECISIONS, known limits). The board checks only that a packet is addressed to
/// this phone and, for "seen", that it answers the active search.
final class SeekBoard {
    // MARK: - Types

    /// How many copies the engine sends of a packet and how far apart: the first at once, copy
    /// `n` after `n × spacing`, each as a fresh frame around a newly sealed copy.
    struct Burst: Equatable, Sendable {
        static let standard = Burst(count: 3, spacing: 1.5)

        var count: Int
        var spacing: TimeInterval

        var copyDelays: [TimeInterval] {
            count > 1 ? (1..<count).map { TimeInterval($0) * spacing } : []
        }
    }

    /// What a local action, a tick or an incoming packet asks the engine to send.
    struct Outgoing: Equatable, Sendable {
        /// In the order to send them.
        var packets: [SeekPacket]
        /// Send each of `packets` this way; `nil` means one copy each.
        var burst: Burst?

        static let none = Outgoing(packets: [], burst: nil)
        var isEmpty: Bool { packets.isEmpty }
    }

    /// What the engine must emit as `FriendFinderEvent`.
    enum Event: Equatable, Sendable {
        /// A friend started looking for this user (once per search).
        case received(from: FriendID)
        /// The friend this user looks for reported "seen" (once per search).
        case seen(by: FriendID)
    }

    /// What `handle` and `tick` changed.
    struct Update: Equatable, Sendable {
        var outgoing = Outgoing.none
        var events: [Event] = []
        /// `seekState` changed.
        var seekingChanged = false
        /// `incoming(now:)` changed.
        var incomingChanged = false
    }

    /// Numbers only, for diagnostics.
    struct Counters: Equatable, Sendable {
        /// Searches this phone's user started (a restart of the same friend counts).
        var started = 0
        /// Searches that ended by `stopSeeking`, by a replacement or by `maxDuration`.
        var stopped = 0
        var timedOut = 0
        /// "seeking" packets built by `tick` (refreshes), not counting burst copies.
        var refreshesSent = 0
        /// "seen" packets built (acknowledgements and answers to a refresh).
        var seenSent = 0
        /// New incoming searches: one per (seeker, nonce).
        var received = 0
        /// Refresh copies of a search already known.
        var refreshesReceived = 0
        /// "seen" packets that answered this phone's search.
        var seenReceived = 0
        var stoppedReceived = 0
        /// Packets not for this phone, from itself, not matching a search, or late copies of a
        /// stopped one.
        var ignored = 0
    }

    private struct Search {
        var friend: FriendID
        var nonce: UInt32
        var startedAt: Date
        var seenAt: Date?
        var nextRefreshAt: Date
    }

    /// One incoming search, or the memory of one.
    private struct Heard {
        var from: FriendID
        var nonce: UInt32
        var receivedAt: Date
        var lastRefreshAt: Date
        var acknowledged = false
        /// "stopped" arrived: never shown again, and a late "seeking" copy of it is ignored.
        var stopped = false
        var lastSeenReplyAt: Date?
    }

    /// Wraps the injected generator so it can be stored and used with `inout`.
    private struct AnyGenerator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    // MARK: - State

    let me: FriendID
    let config: SeekConfig
    private(set) var counters = Counters()
    private var random: AnyGenerator
    private var search: Search?
    private var lastNonce: UInt32?
    /// Oldest first.
    private var heard: [Heard] = []

    init(
        me: FriendID,
        config: SeekConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.me = me
        self.config = config
        self.random = AnyGenerator(base: random)
    }

    // MARK: - Reading

    /// The search this phone's user started, or `nil`.
    var seekState: SeekState? {
        search.map { SeekState(friend: $0.friend, startedAt: $0.startedAt, seenAt: $0.seenAt) }
    }

    /// Who is looking for this phone's user at `now`, newest first. Pure: an entry that
    /// `incomingLifetime` has passed is simply not listed.
    func incoming(now: Date) -> [IncomingSeek] {
        shown(now: now).map { IncomingSeek(from: $0.from, receivedAt: $0.receivedAt, acknowledged: $0.acknowledged) }
    }

    /// The moment the list `incoming(now:)` next loses an entry by age; `nil` when it holds none.
    func nextIncomingExpiry(now: Date) -> Date? {
        shown(now: now).map { $0.lastRefreshAt.addingTimeInterval(config.incomingLifetime) }.min()
    }

    // MARK: - Local actions

    /// Starts looking for `friend`. Sends "seeking" as a burst. A search for another friend is
    /// replaced: that friend is sent "stopped" (a burst) first. A search for the same friend that
    /// is still running does nothing, until the friend has reported "seen": then this is a new
    /// search, with a new nonce, so the friend is told again. Looking for oneself does nothing.
    func startSeeking(_ friend: FriendID, now: Date) -> Update {
        guard friend != me else { return Update() }
        if let current = search, current.friend == friend, current.seenAt == nil { return Update() }
        var update = Update()
        var packets: [SeekPacket] = []
        if let old = search {
            packets.append(SeekPacket(from: me, to: old.friend, kind: .stopped, nonce: old.nonce))
            counters.stopped += 1
        }
        let nonce = freshNonce()
        search = Search(
            friend: friend, nonce: nonce, startedAt: now, seenAt: nil,
            nextRefreshAt: now.addingTimeInterval(config.refreshInterval)
        )
        counters.started += 1
        packets.append(SeekPacket(from: me, to: friend, kind: .seeking, nonce: nonce))
        update.outgoing = Outgoing(packets: packets, burst: config.burst)
        update.seekingChanged = true
        return update
    }

    /// Ends the search with "stopped" as a burst. Nothing when none runs.
    func stopSeeking(now: Date) -> Update {
        guard let old = search else { return Update() }
        search = nil
        counters.stopped += 1
        var update = Update()
        update.outgoing = Outgoing(
            packets: [SeekPacket(from: me, to: old.friend, kind: .stopped, nonce: old.nonce)],
            burst: config.burst
        )
        update.seekingChanged = true
        return update
    }

    /// This phone's user saw the notice that `friend` is looking for them: marks it and sends
    /// "seen" as a burst, with the seeker's nonce. Nothing when `friend` is not looking for this
    /// user now, or when this search was acknowledged already (a second call re-sends nothing).
    func acknowledge(from friend: FriendID, now: Date) -> Update {
        guard let index = currentIndex(of: friend, now: now), !heard[index].acknowledged else { return Update() }
        heard[index].acknowledged = true
        counters.seenSent += 1
        var update = Update()
        update.outgoing = Outgoing(
            packets: [SeekPacket(from: me, to: friend, kind: .seen, nonce: heard[index].nonce)],
            burst: config.burst
        )
        update.incomingChanged = true
        return update
    }

    // MARK: - Incoming

    /// Takes a decoded packet. The engine has already checked the group, and for "seeking" that
    /// the frame is not more than 30 s old.
    func handle(_ packet: SeekPacket, now: Date) -> Update {
        guard packet.to == me, packet.from != me else {
            counters.ignored += 1
            return Update()
        }
        switch packet.kind {
        case .seeking: return handleSeeking(packet, now: now)
        case .seen: return handleSeen(packet, now: now)
        case .stopped: return handleStopped(packet, now: now)
        }
    }

    private func handleSeeking(_ packet: SeekPacket, now: Date) -> Update {
        let before = incoming(now: now)
        var update = Update()
        if let index = index(of: packet.from, nonce: packet.nonce) {
            guard !heard[index].stopped else {
                counters.ignored += 1
                return update
            }
            counters.refreshesReceived += 1
            heard[index].lastRefreshAt = now
            if heard[index].acknowledged, replyAllowed(heard[index], now: now) {
                heard[index].lastSeenReplyAt = now
                counters.seenSent += 1
                update.outgoing = Outgoing(
                    packets: [SeekPacket(from: me, to: packet.from, kind: .seen, nonce: packet.nonce)], burst: nil
                )
            }
        } else {
            counters.received += 1
            remember(Heard(from: packet.from, nonce: packet.nonce, receivedAt: now, lastRefreshAt: now), now: now)
            update.events = [.received(from: packet.from)]
        }
        update.incomingChanged = incoming(now: now) != before
        return update
    }

    private func handleSeen(_ packet: SeekPacket, now: Date) -> Update {
        guard var current = search, current.friend == packet.from, current.nonce == packet.nonce else {
            counters.ignored += 1
            return Update()
        }
        counters.seenReceived += 1
        guard current.seenAt == nil else { return Update() }
        current.seenAt = now
        search = current
        var update = Update()
        update.events = [.seen(by: packet.from)]
        update.seekingChanged = true
        return update
    }

    private func handleStopped(_ packet: SeekPacket, now: Date) -> Update {
        counters.stoppedReceived += 1
        let before = incoming(now: now)
        if let index = index(of: packet.from, nonce: packet.nonce) {
            heard[index].stopped = true
        } else {
            // "Stopped" before "seeking" (the frames overtook each other): remember it, so the
            // late "seeking" does not bring the search back.
            var entry = Heard(from: packet.from, nonce: packet.nonce, receivedAt: now, lastRefreshAt: now)
            entry.stopped = true
            remember(entry, now: now)
        }
        var update = Update()
        update.incomingChanged = incoming(now: now) != before
        return update
    }

    // MARK: - Time

    /// Sends "seeking" again when it is due (one copy), ends a search that reached `maxDuration`
    /// (with "stopped" as a burst), and forgets incoming searches long past. It does not report
    /// an incoming search that expired: the engine publishes `incoming(now:)` after every tick.
    func tick(now: Date) -> Update {
        var update = Update()
        forgetOld(now: now)
        if var current = search {
            let age = now.timeIntervalSince(current.startedAt)
            if age >= config.maxDuration {
                search = nil
                counters.stopped += 1
                counters.timedOut += 1
                update.outgoing = Outgoing(
                    packets: [SeekPacket(from: me, to: current.friend, kind: .stopped, nonce: current.nonce)],
                    burst: config.burst
                )
                update.seekingChanged = true
            } else if current.seenAt == nil {
                // A clock that went back leaves the due time far away: bring it in.
                let wait = current.nextRefreshAt.timeIntervalSince(now)
                if wait <= 0 || wait > config.refreshInterval {
                    if wait <= 0 {
                        counters.refreshesSent += 1
                        update.outgoing = Outgoing(
                            packets: [SeekPacket(from: me, to: current.friend, kind: .seeking, nonce: current.nonce)],
                            burst: nil
                        )
                    }
                    current.nextRefreshAt = now.addingTimeInterval(config.refreshInterval)
                    search = current
                }
            }
        }
        return update
    }

    /// Forgets everything: the search, the incoming searches and the counters. For leaving the group.
    func reset() {
        search = nil
        lastNonce = nil
        heard.removeAll()
        counters = Counters()
    }

    // MARK: - Private

    /// The entries `incoming(now:)` lists: for each seeker the newest search, if not stopped and
    /// not past `incomingLifetime`; newest first.
    private func shown(now: Date) -> [Heard] {
        var newest: [FriendID: Heard] = [:]
        // A stopped search is never shown, and does not hide an older one of the same seeker:
        // its "stopped" is the seeker's own word that it is over.
        for entry in heard where !entry.stopped {
            if let other = newest[entry.from], other.receivedAt > entry.receivedAt { continue }
            newest[entry.from] = entry
        }
        return newest.values
            .filter { isVisible($0, now: now) }
            .sorted { lhs, rhs in
                if lhs.receivedAt != rhs.receivedAt { return lhs.receivedAt > rhs.receivedAt }
                return lhs.from.rawValue < rhs.from.rawValue
            }
    }

    private func isVisible(_ entry: Heard, now: Date) -> Bool {
        guard !entry.stopped else { return false }
        let elapsed = now.timeIntervalSince(entry.lastRefreshAt)
        // A negative elapsed time is a clock that went back: still fresh.
        return elapsed < config.incomingLifetime
    }

    private func replyAllowed(_ entry: Heard, now: Date) -> Bool {
        guard let last = entry.lastSeenReplyAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed < 0 || elapsed >= config.seenReplySpacing
    }

    private func index(of from: FriendID, nonce: UInt32) -> Int? {
        heard.firstIndex { $0.from == from && $0.nonce == nonce }
    }

    /// The entry that `incoming(now:)` shows for `friend`, if any.
    private func currentIndex(of friend: FriendID, now: Date) -> Int? {
        var best: Int?
        for (index, entry) in heard.enumerated() where entry.from == friend && !entry.stopped {
            if let current = best, heard[current].receivedAt > entry.receivedAt { continue }
            best = index
        }
        guard let best, isVisible(heard[best], now: now) else { return nil }
        return best
    }

    private func remember(_ entry: Heard, now: Date) {
        heard.append(entry)
        let excess = heard.count - config.memoryCapacity
        guard excess > 0 else { return }
        // Entries that are no longer shown go first, then the least recently refreshed.
        let order = heard.indices.sorted { lhs, rhs in
            let lhsShown = isVisible(heard[lhs], now: now)
            let rhsShown = isVisible(heard[rhs], now: now)
            if lhsShown != rhsShown { return !lhsShown }
            return heard[lhs].lastRefreshAt < heard[rhs].lastRefreshAt
        }
        let drop = Set(order.prefix(excess).filter { heard[$0].nonce != entry.nonce || heard[$0].from != entry.from })
        heard = heard.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
    }

    private func forgetOld(now: Date) {
        heard.removeAll { now.timeIntervalSince($0.lastRefreshAt) >= config.memoryLifetime }
    }

    /// A random nonce that differs from the last one used.
    private func freshNonce() -> UInt32 {
        var nonce: UInt32
        repeat {
            nonce = UInt32.random(in: .min ... .max, using: &random)
        } while nonce == lastNonce
        lastNonce = nonce
        return nonce
    }
}
