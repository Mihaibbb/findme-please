import FriendFinderKit
import SwiftUI

/// The precise view of the friend compass: the distance to the centimetre, the arrow relative to
/// the phone (no north rose: ultra-wideband knows nothing of north) and the hint to hold the phone
/// upright when there is no direction.
struct PreciseView: View {
    let name: String
    let precise: PreciseRange
    @ScaledMetric(relativeTo: .largeTitle) private var distanceSize = 56.0
    @Environment(\.scenePhase) private var scenePhase
    @State private var haptics = PrecisionHaptics()

    private static let nextToMeters = 0.5

    var body: some View {
        VStack(spacing: 18) {
            if let relative = precise.relativeDirectionDegrees {
                // A reading relative to the phone: the rose would claim a north that is not there.
                CompassArrow(bearing: relative, heading: 0, showsRose: false)
                    .frame(width: 240, height: 240)
                    .accessibilityElement()
                    .accessibilityLabel(Strings.arrowLabel(target: name))
                    .accessibilityValue(Strings.direction(relativeAngle: relative))
                    .accessibilityAddTraits(.updatesFrequently)
                Text(Strings.direction(relativeAngle: relative))
                    .font(.title2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(Strings.precisionDistance(meters: precise.distanceMeters))
                .font(.system(size: distanceSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.2), value: precise.distanceMeters)
            if precise.distanceMeters < Self.nextToMeters {
                Text(Strings.precisionNextTo(name: name))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.tint)
            }
            if precise.relativeDirectionDegrees == nil || precise.directionNeedsCamera {
                Label(Strings.precisionHint, systemImage: "iphone.gen3")
                    .font(.callout)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .onChange(of: precise.distanceMeters, initial: true) { _, distance in
            if scenePhase == .active { haptics.update(distance: distance) }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { haptics.update(distance: precise.distanceMeters) } else { haptics.stop() }
        }
        .onDisappear { haptics.stop() }
    }
}

/// The line under the normal compass while precise finding searches, or one sentence on why it
/// does not run. Nothing when the phone has no ultra-wideband or nothing was started.
struct PrecisionNote: View {
    let display: PrecisionDisplay
    let name: String

    var body: some View {
        switch display {
        case .none, .ranging:
            EmptyView()
        case .searching:
            HStack(spacing: 8) {
                ProgressView()
                Text(Strings.precisionSearching)
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        case let .unavailable(reason):
            Text(Strings.precisionUnavailable(reason, name: name))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Starts precise finding while the compass of `friend` is open and the friend is near, and
/// stops it on leaving the screen.
private struct PrecisionSession: ViewModifier {
    let model: AppModel
    let friend: FriendID
    @State private var running = false

    /// GPS distance to the friend; `nil` when unknown.
    private var distance: Double? {
        guard let target = model.friends.first(where: { $0.id == friend }), !target.isPaused,
              let theirs = target.coordinate, let mine = model.me.coordinate else { return nil }
        return Geo.distanceMeters(from: mine, to: theirs)
    }

    private var isPaused: Bool { model.friends.first { $0.id == friend }?.isPaused ?? false }

    func body(content: Content) -> some View {
        let wants = model.precision.isSupported && !isPaused && PrecisionPolicy.wants(distance: distance, wasRunning: running)
        content
            .onChange(of: wants, initial: true) { _, new in running = new }
            .task(id: wants) {
                guard wants else { return }
                await model.precision.start(friend)
                // Returns at once when cancelled: the sleep is only a way to wait for that.
                try? await Task.sleep(for: .seconds(1_000_000))
                await model.precision.stop()
            }
    }
}

extension View {
    func precisionSession(_ model: AppModel, friend: FriendID) -> some View {
        modifier(PrecisionSession(model: model, friend: friend))
    }
}

#Preview("Precis, 1,2 m") {
    PreciseView(name: "Ana", precise: PreciseRange(distanceMeters: 1.2, relativeDirectionDegrees: 25, directionNeedsCamera: false))
        .padding()
}

#Preview("Precis, fără direcție") {
    PreciseView(name: "Ana", precise: PreciseRange(distanceMeters: 3.4, relativeDirectionDegrees: nil, directionNeedsCamera: true))
        .padding()
}
