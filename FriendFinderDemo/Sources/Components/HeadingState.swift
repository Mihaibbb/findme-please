@preconcurrency import CoreMotion
import Foundation
import Observation
import os

/// My heading, kept apart from my position: it changes several times a second while the person
/// turns, and only the few views that draw a direction should redraw for it.
///
/// What the engine publishes goes through one `HeadingFilter` here, so every view that turns with
/// the phone (the dial, the arrows, the cone on my dot, the words, the heading-up map, the Live
/// Activity) sees the same calm direction: dead band, smoothing, bad readings ignored.
@MainActor @Observable
final class HeadingState {
    /// The angle to ROTATE BY, continuous (it does not wrap at 360, so a turn across north is a
    /// small turn); `nil` when there is no heading. Equal to `degrees` modulo 360.
    private(set) var continuous: Double?

    /// Degrees clockwise from north, 0..<360, filtered; `nil` when the phone gives none or the
    /// compass has been bad for more than 5 s. For words, VoiceOver and the Live Activity: for
    /// anything that turns, use `continuous`.
    var degrees: Double? { continuous.map(HeadingFilter.wrap) }

    /// True while the last good direction is kept (bad readings, or the phone face down).
    var isFrozen: Bool { filter.state == .frozen }

    @ObservationIgnored private var filter = HeadingFilter()
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var motion: CMMotionManager?

    init(degrees: Double? = nil) {
        if let degrees {
            filter.feed(degrees: degrees, accuracy: nil, at: Self.now)
            continuous = filter.display
        }
    }

    deinit {
        clock?.cancel()
    }

    /// What the engine says now: `degrees` nil when it has no heading; `accuracy` is the compass's
    /// own error estimate in degrees, nil when unknown.
    func receive(degrees: Double?, accuracy: Double?) {
        startPostureWatch()
        filter.feed(degrees: degrees, accuracy: accuracy, at: Self.now)
        publish()
        #if DEBUG
        Self.log(raw: degrees, accuracy: accuracy, filter: filter)
        #endif
        startClockIfNeeded()
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Only a change worth a redraw is published.
    private func publish() {
        let new = filter.display
        switch (continuous, new) {
        case (nil, nil): return
        case let (old?, new?) where abs(old - new) < 0.1: return
        default: continuous = new
        }
    }

    /// The smoothing arrives at its target after the last reading, and a freeze runs out, with no
    /// new reading: a light clock (20 Hz) runs only while there is something left to do.
    private func startClockIfNeeded() {
        guard clock == nil, filter.needsAdvance else { return }
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                self.filter.advance(to: Self.now)
                self.publish()
                if !self.filter.needsAdvance {
                    self.clock = nil
                    return
                }
            }
        }
    }

    /// The accelerometer says when the phone lies face down, where the compass cannot be read.
    /// Started with the first reading; a phone with no accelerometer (the simulator) stays normal.
    private func startPostureWatch() {
        guard motion == nil else { return }
        let manager = CMMotionManager()
        guard manager.isAccelerometerAvailable else { return }
        motion = manager
        manager.accelerometerUpdateInterval = 0.2
        manager.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self else {
                manager.stopAccelerometerUpdates()
                return
            }
            guard let gravity = data?.acceleration else { return }
            let posture = HeadingFilter.posture(gravityX: gravity.x, y: gravity.y, z: gravity.z)
            self.filter.setPosture(posture, at: Self.now)
            self.publish()
        }
    }

    #if DEBUG
    /// `-FFLogHeading YES`: one line per reading with numbers only (raw degrees, the compass's
    /// accuracy, the filtered angle, the state), for a phone run (docs/TESTS_DEVICE.md).
    private static let logs = UserDefaults.standard.bool(forKey: "FFLogHeading")
    private static let logger = Logger(subsystem: "app.findme.FriendFinderDemo", category: "heading")

    private static func log(raw: Double?, accuracy: Double?, filter: HeadingFilter) {
        guard logs else { return }
        let rawText = raw.map { String(format: "%.1f", $0) } ?? "-"
        let accuracyText = accuracy.map { String(format: "%.1f", $0) } ?? "-"
        let shown = filter.degrees.map { String(format: "%.1f", $0) } ?? "-"
        let continuous = filter.display.map { String(format: "%.1f", $0) } ?? "-"
        logger.notice("heading raw=\(rawText, privacy: .public) accuracy=\(accuracyText, privacy: .public) shown=\(shown, privacy: .public) continuous=\(continuous, privacy: .public) state=\(String(describing: filter.state), privacy: .public)")
    }
    #endif
}
