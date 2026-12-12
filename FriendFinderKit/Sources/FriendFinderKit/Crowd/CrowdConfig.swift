import Foundation

/// Every number `CrowdReporter` uses.
struct CrowdConfig: Sendable, Equatable {
    // MARK: Reports

    /// Seconds between reports while the cell stays the same.
    var reportInterval: TimeInterval = 60
    /// Reports are never closer together than this, even when the cell changes.
    var minimumReportSpacing: TimeInterval = 15
    /// A fix older than this many seconds is not reported.
    var maxFixAge: TimeInterval = 60
    /// A fix whose horizontal accuracy is worse than this many meters is not reported.
    var maxAccuracyMeters: Double = 100

    // MARK: Token

    /// Random bytes in a token (sent as lowercase hex).
    var tokenByteCount = 16
    /// Nominal seconds a token lives before it is replaced.
    var tokenLifetime: TimeInterval = 600
    /// The lifetime is moved by a uniform random amount within plus or minus this many seconds.
    var tokenLifetimeJitter: TimeInterval = 60

    // MARK: Counts

    /// Seconds between count fetches while started and a fix exists.
    var fetchInterval: TimeInterval = 30
    /// Cells on each side of the current cell that a fetch covers (1...40 on the server). The most
    /// the server allows: 40 cells of 50 m are about 2 km each way, so the layer covers a whole
    /// venue and its surroundings, not only the street around the user. The answer is capped by
    /// the number of occupied cells, not by this square, so the larger area costs little.
    var fetchRadius = 40

    // MARK: Requests

    /// A service call not answered within this many seconds counts as failed.
    var requestTimeout: TimeInterval = 20

    static let standard = CrowdConfig()
}
