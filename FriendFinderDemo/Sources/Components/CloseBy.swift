import FriendFinderKit
import SwiftUI

/// The "close by" decision: when the target is nearer than the phones' GPS can tell apart, the
/// direction worked out from two positions is noise, so no arrow is shown; the distance and its
/// margin are shown instead.
enum CloseBy {
    static let thresholdMeters = 10.0
    /// A friend who is close stays close until the distance passes this multiple of the threshold,
    /// so a distance that hovers around the limit does not flip the screen back and forth.
    static let exitFactor = 1.5

    /// The distance under which the arrow is noise: 10 m, or the larger of the two accuracies.
    static func threshold(myAccuracy: Double?, friendAccuracy: Double?) -> Double {
        max(thresholdMeters, myAccuracy ?? 0, friendAccuracy ?? 0)
    }

    /// True when `distance` is under the threshold. Once close (`wasClose`) it stays true up to
    /// `exitFactor` times that. Never true for a position that is not live: an old fix says nothing
    /// about where the friend is now.
    static func isClose(
        distance: Double,
        myAccuracy: Double?,
        friendAccuracy: Double?,
        freshness: Freshness?,
        wasClose: Bool = false
    ) -> Bool {
        guard freshness == .live else { return false }
        let threshold = threshold(myAccuracy: myAccuracy, friendAccuracy: friendAccuracy)
        return distance < (wasClose ? threshold * exitFactor : threshold)
    }

    /// How far off the distance between two GPS positions may be, in whole metres, rounded up:
    /// the two accuracies combined. `nil` when neither phone gave one.
    static func margin(myAccuracy: Double?, friendAccuracy: Double?) -> Int? {
        guard myAccuracy != nil || friendAccuracy != nil else { return nil }
        let a = max(0, myAccuracy ?? 0), b = max(0, friendAccuracy ?? 0)
        return max(1, Int((a * a + b * b).squareRoot().rounded(.up)))
    }

    /// The distance as shown at close range: whole metres under 20 m, then to 5 m.
    static func roundedMeters(_ meters: Double) -> Int {
        if meters < 20 { return max(1, Int(meters.rounded())) }
        return Int((meters / 5).rounded()) * 5
    }

    /// "aproximativ 6 m", for the small space on the card.
    static func distanceText(meters: Double) -> String {
        Strings.closeByApproximately(meters: roundedMeters(meters))
    }
}

/// A precise distance and direction from ultra-wideband ranging (Nearby Interaction, decision 46).
/// The package does not provide it yet; see `FriendCompassReading.precise`.
struct PreciseRange: Equatable {
    let distanceMeters: Double
    /// Degrees clockwise from the top of the phone; `nil` when the phone measures distance only.
    let relativeDirectionDegrees: Double?
    /// The phone could give a direction if its camera saw the surroundings, and has none now.
    var directionNeedsCamera = false
}

/// What the friend compass shows, worked out from both positions. Pure; the screen only draws it.
struct FriendCompassReading: Equatable {
    let distance: Double
    let bearing: Double
    let freshness: Freshness?
    /// Under the GPS limit: the proximity display replaces the arrow.
    let isClose: Bool
    /// The distance under which the arrow is noise, in metres; sizes the proximity ring.
    let closeLimit: Double
    /// The two accuracies combined, in whole metres; `nil` when unknown.
    let margin: Int?
    /// EXTENSION POINT for ultra-wideband ranging (decision 46). When the package gives a precise
    /// distance and direction for this friend, set it here: the compass then shows a precise arrow
    /// and distance in place of the proximity display. Always `nil` until that lands.
    var precise: PreciseRange?
    /// What the Bluetooth signal says, while the friend is heard directly.
    var proximity: FriendProximity?

    static func make(friend: FriendState, target: Coordinate, me: SelfState, mine: Coordinate, wasClose: Bool, now: Date) -> FriendCompassReading {
        let distance = Geo.distanceMeters(from: mine, to: target)
        let freshness = friend.freshness(at: now)
        return FriendCompassReading(
            distance: distance,
            bearing: Geo.bearingDegrees(from: mine, to: target),
            freshness: freshness,
            isClose: CloseBy.isClose(
                distance: distance, myAccuracy: me.accuracyMeters, friendAccuracy: friend.accuracyMeters,
                freshness: freshness, wasClose: wasClose
            ),
            closeLimit: CloseBy.threshold(myAccuracy: me.accuracyMeters, friendAccuracy: friend.accuracyMeters) * CloseBy.exitFactor,
            margin: CloseBy.margin(myAccuracy: me.accuracyMeters, friendAccuracy: friend.accuracyMeters),
            precise: nil,
            proximity: friend.proximity
        )
    }
}

/// Close range: no arrow, because GPS cannot give a direction there, but a large display that
/// still says something true and changes as the person walks: the distance with its margin and a
/// ring that tightens as the distance shrinks.
struct ProximityView: View {
    /// "Ana e aproape."
    let title: String
    /// "aproximativ 6 m, cu o marjă de 8 m", or "Ești chiar aici."
    let distanceLine: String
    /// Why there is no arrow and what to do; `nil` when nothing needs explaining.
    let explanation: String?
    /// 0 when on top of the target, 1 at the edge of close range.
    let nearness: Double
    var opacity = 1.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var titleSize = 30.0
    @State private var pulsing = false

    private static let side: CGFloat = 240

    var body: some View {
        VStack(spacing: 18) {
            rings
            VStack(spacing: 8) {
                Text(title)
                    .font(.system(size: titleSize, weight: .bold, design: .rounded))
                Text(distanceLine)
                    .font(.title2.weight(.semibold))
                if let explanation {
                    Text(explanation)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, distanceLine, explanation].compactMap { $0 }.joined(separator: " "))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
    }

    /// Me in the middle; the tinted ring is where the friend is, about, and tightens as they near.
    private var rings: some View {
        let fraction = 0.22 + 0.78 * min(1, max(0, nearness))
        return ZStack {
            Circle()
                .stroke(.quaternary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            Circle()
                .stroke(.tint.opacity(0.35), lineWidth: 3)
                .scaleEffect(pulsing ? fraction * 1.25 : fraction)
                .opacity(pulsing ? 0 : 0.8)
            Circle()
                .fill(Color.primary.opacity(0.06))
                .overlay { Circle().stroke(.tint, lineWidth: 6) }
                .scaleEffect(fraction)
                .animation(.spring(duration: 0.6), value: fraction)
            // Me, named, so the dot is not read as the friend: the ring is where she is.
            Circle()
                .fill(BrandTheme.active.me)
                .frame(width: 18, height: 18)
                .overlay { Circle().strokeBorder(.white, lineWidth: 3) }
                .overlay {
                    Text(Strings.meMarker)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .fixedSize()
                        .offset(y: 20)
                }
        }
        .frame(width: Self.side, height: Self.side)
        .opacity(opacity)
        .accessibilityHidden(true)
    }
}

#Preview("Aproape") {
    ProximityView(
        title: Strings.closeByTitle(name: "Ana"),
        distanceLine: Strings.closeByDistance(meters: 6, margin: 8),
        explanation: Strings.closeByExplanation,
        nearness: 6.0 / 15
    )
    .padding()
}

#Preview("Aproape, la limită") {
    ProximityView(
        title: Strings.closeByTitle(name: "Ana"),
        distanceLine: Strings.closeByDistance(meters: 14, margin: 12),
        explanation: Strings.closeByExplanation,
        nearness: 14.0 / 18
    )
    .padding()
}
