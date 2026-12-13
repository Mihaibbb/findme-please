import Foundation

// Clock correction between phones for Drop Sync, a simplified NTP without a server
// (WIRE_FORMAT §19, "Clock correction"; DECISIONS 75 and 77).
//
// Every phone keeps an offset: its "mesh time" is its own wall clock plus that offset. Drops
// carry `fireAt` in mesh time, so phones whose mesh times agree light up together even when
// their own clocks do not.
//
// A round asks the neighbours, over one link-local frame of type `timeSync` (ttl 0, never
// relayed), for their mesh time, twice 0.4 s apart. A neighbour answers on that link only with
// the time it heard the request and the time it answered. With the four timestamps of NTP the
// phone gets, per neighbour, the offset to that neighbour's mesh time and the round-trip
// delay; it keeps the sample with the smallest delay and drops those slower than 250 ms.
//
// The frames are unsigned, so the correction is bounded (DECISIONS 77):
// - with three samples or more, samples farther than 0.4 s from their median are ignored;
// - the phone moves by the median of {0, the samples left}, at most 0.5 s per round;
// - the offset never exceeds ±2 s in total: the system clocks are set by the network and only
//   need a fine correction; a phone set wrong by hand stays wrong.
// - no correction from a single sample unless the phone has only one neighbour at all, and one
//   sample per link per round.
// There is no leader: every phone moves towards its neighbours, so the mesh converges to a
// common time. One lying neighbour cannot move a phone that has others, but liars that are as
// many as the honest neighbours win the median: they can shift the phone by 2 s in all, never
// more, and they cannot light it or stop a drop. A show effect, not a security boundary.
// When rounds run (only while a drop is pending or just after organizer activity) is the
// hub's decision.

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
    static let maxCorrection: TimeInterval = 2
    /// One round moves the offset by at most this.
    static let maxStep: TimeInterval = 0.5
    /// With three samples or more, one farther than this from the median is an outlier.
    static let outlierDistance: TimeInterval = 0.4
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

    /// Moves the offset by the median of {0, the round's samples without outliers}, at most
    /// `maxStep`, and starts a new round. Returns the change applied (0 without samples).
    /// There is one sample per link: a neighbour cannot vote twice. Nothing is applied from
    /// fewer than two samples unless `neighbours`, the neighbours this phone has in all, is one
    /// or none: one voice among several is not enough (DECISIONS 82).
    @discardableResult
    mutating func finishRound(neighbours: Int = 1) -> TimeInterval {
        var samples = round.values.map(\.offset)
        round.removeAll()
        if samples.count >= 3 {
            let middle = Self.median(samples)
            samples = samples.filter { abs($0 - middle) <= Self.outlierDistance }
        }
        guard samples.count >= 2 || (samples.count == 1 && neighbours <= 1) else {
            lastRoundNeighbours = 0
            return 0
        }
        lastRoundNeighbours = samples.count
        let step = min(Self.maxStep, max(-Self.maxStep, Self.gain * Self.median(samples + [0])))
        let updated = min(Self.maxCorrection, max(-Self.maxCorrection, offset + step))
        let change = updated - offset
        offset = updated
        return change
    }

    /// Forgets the samples of the round in progress without applying them.
    mutating func discardRound() {
        round.removeAll()
    }

    static func median(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }
}
