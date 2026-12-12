import Foundation

// Clock correction between phones for Drop Sync, a simplified NTP without a server
// (WIRE_FORMAT §14, "Clock correction").
//
// Every phone keeps an offset: its "mesh time" is its own wall clock plus that offset. Drops
// carry `fireAt` in mesh time, so phones whose mesh times agree light up together even when
// their own clocks do not.
//
// Each round (every 10 s plus up to 5 s), a phone asks its neighbours, over one link-local
// frame of type `timeSync` (ttl 0, never relayed), for their mesh time, twice 0.4 s apart. A
// neighbour answers on that link only with the time it heard the request and the time it
// answered. With the four timestamps of NTP the phone gets, per neighbour, the offset to that
// neighbour's mesh time and the round-trip delay; it keeps the sample with the smallest delay
// and drops those slower than 250 ms. At the end of the round it moves its offset by the
// median of {0, the neighbours' offsets}: there is no leader, every phone moves towards its
// neighbours, so the whole mesh converges to a common time, and one neighbour lying about its
// time cannot move it alone. The offset never exceeds ±5 s: the system clocks are set by the
// network and only need a fine correction; a phone set wrong by hand stays wrong.

/// One `timeSync` payload, 34 bytes. Times are microseconds of mesh time since the Unix epoch.
///
///     offset 0,  1 byte : version = 1
///     offset 1,  1 byte : kind: 0 request, 1 reply
///     offset 2,  8 bytes: request ID (random, chosen by the asking phone)
///     offset 10, 8 bytes: t1, when the request was sent (asking phone)
///     offset 18, 8 bytes: t2, when the request arrived (answering phone); 0 in a request
///     offset 26, 8 bytes: t3, when the reply was sent (answering phone); 0 in a request
struct TimeSyncMessage: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case request = 0
        case reply = 1
    }

    static let version: UInt8 = 1
    static let size = 34

    var kind: Kind
    var requestID: UInt64
    var t1: Int64
    var t2: Int64
    var t3: Int64

    func encoded() -> Data {
        var data = Data(capacity: Self.size)
        data.append(Self.version)
        data.append(kind.rawValue)
        data.append(requestID.bigEndianBytes)
        for value in [t1, t2, t3] {
            data.append(UInt64(bitPattern: value).bigEndianBytes)
        }
        return data
    }

    init(kind: Kind, requestID: UInt64, t1: Int64, t2: Int64 = 0, t3: Int64 = 0) {
        self.kind = kind
        self.requestID = requestID
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
    }

    /// `nil` unless exactly 34 bytes, version 1 and a known kind.
    init?(decoding data: Data) {
        guard data.count == Self.size else { return nil }
        let bytes = Data(data)
        guard bytes[0] == Self.version, let kind = Kind(rawValue: bytes[1]) else { return nil }
        func value(at offset: Int) -> UInt64 {
            bytes[offset..<offset + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        }
        self.kind = kind
        requestID = value(at: 2)
        t1 = Int64(bitPattern: value(at: 10))
        t2 = Int64(bitPattern: value(at: 18))
        t3 = Int64(bitPattern: value(at: 26))
    }

    static func micros(_ date: Date) -> Int64 {
        let value = (date.timeIntervalSince1970 * 1_000_000).rounded()
        guard value.isFinite else { return 0 }
        return Int64(max(Double(Int64.min / 2), min(Double(Int64.max / 2), value)))
    }

    static func seconds(_ micros: Int64) -> TimeInterval {
        TimeInterval(micros) / 1_000_000
    }
}

/// The offset estimate. Pure value; the hub feeds it samples and ends rounds.
struct ClockSyncEstimator: Sendable {
    /// The offset never goes past this, either way.
    static let maxCorrection: TimeInterval = 5
    /// Samples with a longer round trip are too uncertain and are dropped.
    static let maxDelay: TimeInterval = 0.25
    /// Share of the median offset applied per round.
    static let gain = 1.0

    struct Sample: Equatable, Sendable {
        /// Neighbour's mesh time minus this phone's mesh time.
        var offset: TimeInterval
        var delay: TimeInterval
    }

    /// Added to this phone's wall clock to get mesh time.
    private(set) var offset: TimeInterval = 0
    /// Neighbours that gave a usable sample in the last finished round.
    private(set) var lastRoundNeighbours = 0
    private var round: [LinkID: Sample] = [:]

    /// The NTP formulas, all four times in mesh seconds: t1 and t4 by this phone, t2 and t3 by
    /// the neighbour. Returns the sample kept for `link`, or nil when it was dropped.
    @discardableResult
    mutating func add(link: LinkID, t1: TimeInterval, t2: TimeInterval, t3: TimeInterval, t4: TimeInterval) -> Sample? {
        let delay = (t4 - t1) - (t3 - t2)
        let offset = ((t2 - t1) + (t3 - t4)) / 2
        guard delay.isFinite, offset.isFinite, delay >= -0.005, delay <= Self.maxDelay,
              t4 >= t1, t3 >= t2 else { return nil }
        let sample = Sample(offset: offset, delay: max(0, delay))
        if let kept = round[link], kept.delay <= sample.delay { return kept }
        round[link] = sample
        return sample
    }

    /// Moves the offset by the median of {0, the round's samples} and starts a new
    /// round. Returns the change applied (0 without samples).
    @discardableResult
    mutating func finishRound() -> TimeInterval {
        let samples = round.values.map(\.offset)
        round.removeAll()
        lastRoundNeighbours = samples.count
        guard !samples.isEmpty else { return 0 }
        let step = Self.gain * Self.median(samples + [0])
        let updated = min(Self.maxCorrection, max(-Self.maxCorrection, offset + step))
        let change = updated - offset
        offset = updated
        return change
    }

    static func median(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
