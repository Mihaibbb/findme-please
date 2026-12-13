import SwiftUI

/// Two phones that come together, again and again. Held still with "Reduce Motion".
struct TwoPhonesArt: View {
    @State private var together = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var phoneSize = 76.0

    var body: some View {
        let closed = together || reduceMotion
        ZStack {
            Image(systemName: "iphone.gen3")
                .rotationEffect(.degrees(closed ? 4 : 0))
                .offset(x: closed ? -phoneSize * 0.36 : -phoneSize * 0.9)
            Image(systemName: "iphone.gen3")
                .rotationEffect(.degrees(closed ? -4 : 0))
                .offset(x: closed ? phoneSize * 0.36 : phoneSize * 0.9)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: phoneSize * 0.34, weight: .regular))
                .foregroundStyle(.tint)
                .opacity(closed ? 1 : 0)
                .scaleEffect(closed ? 1 : 0.6)
                .offset(y: -phoneSize * 0.72)
        }
        .font(.system(size: phoneSize, weight: .light))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) { together = true }
        }
    }
}

/// A thin ring that empties over the time the mode stays open. Quiet on purpose: no number and
/// nothing announced; the sheet's own steps carry the meaning.
struct PairingTimeRing: View {
    let startedAt: Date
    let limit: TimeInterval
    var lineWidth: CGFloat = 5

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(startedAt))
            let left = min(1, max(0, 1 - elapsed / limit))
            Circle()
                .stroke(Color.secondary.opacity(0.18), lineWidth: lineWidth)
                .overlay {
                    Circle()
                        .trim(from: 0, to: left)
                        .stroke(BrandTheme.active.primary.opacity(0.6), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
        }
        .accessibilityHidden(true)
    }
}

/// The round stage of a step: the ring with the step's picture inside.
struct RingStage<Content: View>: View {
    let startedAt: Date?
    @ViewBuilder var content: Content
    @ScaledMetric(relativeTo: .largeTitle) private var size = 232.0

    var body: some View {
        ZStack {
            if let startedAt {
                PairingTimeRing(startedAt: startedAt, limit: NearbyPairingCenter.limit)
            }
            content
                .padding(18)
        }
        .frame(width: size, height: size)
    }
}

#Preview("Două telefoane") {
    RingStage(startedAt: .now) { TwoPhonesArt() }
}
