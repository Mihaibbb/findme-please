import Foundation

/// Decides whether a position frame the engine just built also goes to the internet
/// (docs/PLAN.md, "Ritm de trimitere"). Pure value type; the engine owns one on its queue.
///
/// A position is published when nothing was published yet (since the last `reset`), when
/// the last one is at least `interval` old (or the wall clock went back), when the state
/// changed between fix, no fix and paused, or when the fix moved at least
/// `moveThresholdMeters` from the last published one. Positions are only built on the
/// Bluetooth cadence, so the internet one is "the first Bluetooth send at least `interval`
/// after the last publish".
struct InternetPositionCadence: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case fix
        case noFix
        case paused
    }

    let interval: TimeInterval
    let moveThresholdMeters: Double

    private(set) var lastPublishedAt: Date?
    private(set) var lastKind: Kind?
    /// The coordinate of the last published fix; nil when the last publish carried none.
    private(set) var lastCoordinate: Coordinate?

    init(interval: TimeInterval, moveThresholdMeters: Double) {
        self.interval = interval
        self.moveThresholdMeters = moveThresholdMeters
    }

    func shouldPublish(_ state: PositionPacket.State, now: Date) -> Bool {
        guard let lastPublishedAt, let lastKind else { return true }
        let elapsed = now.timeIntervalSince(lastPublishedAt)
        if elapsed < 0 || elapsed >= interval { return true }
        if Self.kind(of: state) != lastKind { return true }
        if case .fix(let fix) = state, let lastCoordinate,
           Geo.distanceMeters(from: lastCoordinate, to: fix.coordinate) >= moveThresholdMeters {
            return true
        }
        return false
    }

    mutating func recordPublished(_ state: PositionPacket.State, at now: Date) {
        lastPublishedAt = now
        lastKind = Self.kind(of: state)
        if case .fix(let fix) = state {
            lastCoordinate = fix.coordinate
        } else {
            lastCoordinate = nil
        }
    }

    /// Forgets the last publish: the next position is published (new run or new group).
    mutating func reset() {
        lastPublishedAt = nil
        lastKind = nil
        lastCoordinate = nil
    }

    static func kind(of state: PositionPacket.State) -> Kind {
        switch state {
        case .fix: return .fix
        case .noFix: return .noFix
        case .paused: return .paused
        }
    }
}
