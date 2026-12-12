import FriendFinderKit
import Observation
import SwiftUI
import UIKit

/// Mirrors the finder's precision stream and starts and stops the ranging. The package measures;
/// nothing here touches Nearby Interaction.
@MainActor @Observable
final class PrecisionCenter {
    private(set) var state = PrecisionState.idle
    /// This phone has the ultra-wideband hardware.
    let isSupported: Bool

    @ObservationIgnored private let finder: any FriendFinder
    @ObservationIgnored private var streamTask: Task<Void, Never>?

    init(finder: any FriendFinder) {
        self.finder = finder
        isSupported = finder.isPrecisionSupported
        streamTask = Task { [weak self, finder] in
            for await value in finder.precision { self?.state = value }
        }
    }

    func start(_ friend: FriendID) async { await finder.startPrecisionFinding(friend) }
    func stop() async { await finder.stopPrecisionFinding() }

    /// What the compass of `friend` shows of the precise measurement.
    func display(for friend: FriendID) -> PrecisionDisplay {
        PrecisionDisplay.make(state: state, friend: friend, isSupported: isSupported)
    }
}

/// What the friend compass draws for precision finding. Pure, so the mapping can be read alone.
enum PrecisionDisplay: Equatable {
    /// Nothing extra: unsupported, idle, or about another friend.
    case none
    /// "Caut cu precizie…" under the normal compass.
    case searching
    /// The precise view.
    case ranging(PreciseRange)
    /// One sentence under the normal compass.
    case unavailable(PrecisionUnavailableReason)

    static func make(state: PrecisionState, friend: FriendID, isSupported: Bool) -> PrecisionDisplay {
        guard isSupported, state.friend == friend else { return .none }
        switch state.availability {
        case .unsupported:
            return .none
        case let .unavailable(reason):
            return .unavailable(reason)
        case .searching:
            return .searching
        case .ranging:
            guard let reading = state.reading, let distance = reading.distanceMeters else { return .searching }
            return .ranging(PreciseRange(
                distanceMeters: distance,
                relativeDirectionDegrees: reading.directionDegrees,
                directionNeedsCamera: reading.directionNeedsCamera
            ))
        }
    }
}

/// When the compass asks for precise finding: the friend is within 60 m by GPS, or the GPS
/// distance is unknown. Once running it keeps going until 80 m, so a distance that hovers around
/// the limit does not start and stop the ranging.
enum PrecisionPolicy {
    static let startMeters = 60.0
    static let stopMeters = 80.0

    static func wants(distance: Double?, wasRunning: Bool) -> Bool {
        guard let distance else { return true }
        return distance < (wasRunning ? stopMeters : startMeters)
    }
}

extension FriendCompassReading {
    /// The same reading with the precise measurement of the package, when there is one.
    @MainActor
    func withPrecision(_ center: PrecisionCenter, friend: FriendID) -> FriendCompassReading {
        var copy = self
        if case let .ranging(range) = center.display(for: friend) { copy.precise = range }
        return copy
    }
}

// MARK: Haptics

/// Ticks that get denser as the distance shrinks: one per second far away, four per second at
/// the end. Never in the background.
@MainActor
final class PrecisionHaptics {
    private let generator = UIImpactFeedbackGenerator(style: .rigid)
    private var task: Task<Void, Never>?
    private var distance = 6.0

    /// Seconds between two ticks: 1 s from 6 m, 0.25 s (4 per second) from 0.5 m.
    nonisolated static func interval(distance: Double) -> Double {
        let t = min(1, max(0, (distance - 0.5) / 5.5))
        return 0.25 + 0.75 * t
    }

    /// Strength of a tick: stronger as the distance shrinks.
    nonisolated static func intensity(distance: Double) -> Double {
        let t = min(1, max(0, (distance - 0.5) / 5.5))
        return 1 - 0.6 * t
    }

    func update(distance: Double) {
        self.distance = distance
        guard task == nil else { return }
        generator.prepare()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if UIApplication.shared.applicationState == .active {
                    generator.impactOccurred(intensity: Self.intensity(distance: distance))
                }
                try? await Task.sleep(for: .seconds(Self.interval(distance: distance)))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
