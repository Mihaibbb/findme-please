import Foundation

/// The current wall-clock time, injectable so tests control it.
/// Named `WallClock` to stay clear of the standard library's `Clock`.
protocol WallClock: Sendable {
    func now() -> Date
}

struct SystemWallClock: WallClock {
    func now() -> Date { Date() }
}
