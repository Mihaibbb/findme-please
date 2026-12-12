import SwiftUI
import UIKit

/// Ticks that get denser and stronger as the distance shrinks: one per second from 6 m, four per
/// second from half a metre. Never in the background.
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

/// Runs the ticks while `distance` is not nil (a fresh ultra-wideband measurement) and the scene
/// is active; stops them when the measurement goes away, the scene leaves the foreground or the
/// view disappears.
private struct PreciseHaptics: ViewModifier {
    let distance: Double?
    @Environment(\.scenePhase) private var scenePhase
    @State private var haptics = PrecisionHaptics()

    func body(content: Content) -> some View {
        content
            .onChange(of: distance, initial: true) { _, _ in sync() }
            .onChange(of: scenePhase) { _, _ in sync() }
            .onDisappear { haptics.stop() }
    }

    private func sync() {
        if let distance, scenePhase == .active { haptics.update(distance: distance) } else { haptics.stop() }
    }
}

extension View {
    /// Vibration ticks that follow the precise distance to a friend.
    func preciseHaptics(distance: Double?) -> some View {
        modifier(PreciseHaptics(distance: distance))
    }
}
