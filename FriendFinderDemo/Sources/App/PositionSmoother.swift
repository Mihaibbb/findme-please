import FriendFinderKit
import Foundation

/// Turns a stream of GPS fixes that jump about into one steady position per person.
///
/// A phone standing still gets a new fix every few seconds, each a few metres from the last,
/// and now and then one that is far off. Drawn as they come, a friend "teleports". The rules:
/// - a fix inside its own error circle is the same place: drift toward it slowly;
/// - a fix that would need running speed to reach is a jump: wait for the next fix to agree
///   before believing it;
/// - anything else is a real move: follow it, more firmly the better the fix.
/// Pure: the time comes in, nothing is stored but the last shown position per person.
struct PositionSmoother {
    private struct Track {
        var shown: Coordinate
        var at: Date
        var pendingJump: Coordinate?
        var pendingCount = 0
    }

    private var tracks: [UInt64: Track] = [:]

    /// Faster than this between two fixes is not a person walking or running in a crowd.
    static let jumpSpeed = 9.0

    mutating func smooth(key: UInt64, fix: Coordinate?, accuracy: Double?, now: Date) -> Coordinate? {
        guard let fix else {
            tracks[key] = nil
            return nil
        }
        guard var track = tracks[key] else {
            tracks[key] = Track(shown: fix, at: now)
            return fix
        }
        let error = max(5, accuracy ?? 25)
        let distance = Geo.distanceMeters(from: track.shown, to: fix)
        let elapsed = max(0.5, now.timeIntervalSince(track.at))
        let weight: Double
        if distance <= error * 0.6 {
            weight = 0.15
            track.pendingJump = nil
            track.pendingCount = 0
        } else if distance / elapsed > Self.jumpSpeed, distance > error {
            if let pending = track.pendingJump, Geo.distanceMeters(from: pending, to: fix) <= max(error, 15) {
                track.pendingCount += 1
            } else {
                track.pendingJump = fix
                track.pendingCount = 1
            }
            guard track.pendingCount >= 2 else {
                tracks[key] = track
                return track.shown
            }
            weight = 1
            track.pendingJump = nil
            track.pendingCount = 0
        } else {
            weight = error <= 15 ? 0.75 : error <= 40 ? 0.55 : 0.35
            track.pendingJump = nil
            track.pendingCount = 0
        }
        track.shown = Coordinate(
            latitude: track.shown.latitude + (fix.latitude - track.shown.latitude) * weight,
            longitude: track.shown.longitude + (fix.longitude - track.shown.longitude) * weight
        )
        track.at = now
        tracks[key] = track
        return track.shown
    }

    mutating func forget(except keys: Set<UInt64>) {
        tracks = tracks.filter { keys.contains($0.key) }
    }
}
