import SwiftUI

/// The "close by" decision: when the friend is nearer than the phones can tell apart, the arrow
/// is noise and the compass shows a calm ring instead.
enum CloseBy {
    static let thresholdMeters = 10.0

    /// True when `distance` is under 10 m or smaller than the larger of the two accuracies.
    static func isClose(distance: Double, myAccuracy: Double?, friendAccuracy: Double?) -> Bool {
        distance < max(thresholdMeters, myAccuracy ?? 0, friendAccuracy ?? 0)
    }

    /// "sub 10 m" below the threshold, otherwise "aproximativ N m", rounded to 5 m.
    static func distanceText(meters: Double) -> String {
        if meters < thresholdMeters { return Strings.closeByUnder10 }
        let rounded = Int((meters / 5).rounded()) * 5
        return Strings.closeByApproximately(meters: max(rounded, Int(thresholdMeters)))
    }
}

/// A slowly pulsing ring with the text that replaces the arrow when the friend is close by.
struct CloseByView: View {
    let name: String
    let distanceText: String
    var opacity = 1.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title) private var textSize = 28.0
    @State private var pulsing = false

    var body: some View {
        VStack(spacing: 20) {
            ZStack {
                Circle()
                    .stroke(.tint.opacity(0.35), lineWidth: 4)
                    .scaleEffect(pulsing ? 1.0 : 0.6)
                    .opacity(pulsing ? 0.0 : 0.9)
                Circle()
                    .stroke(.tint, lineWidth: 6)
                    .padding(50)
                    .scaleEffect(pulsing ? 1.05 : 0.95)
            }
            .frame(width: 240, height: 240)
            .opacity(opacity)
            .accessibilityHidden(true)
            Text(Strings.closeByTitle(name: name))
                .font(.system(size: textSize, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
            Text(distanceText)
                .font(.title2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Strings.closeByTitle(name: name)) \(distanceText)")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) {
                pulsing = true
            }
        }
    }
}

#Preview("Aproape") {
    CloseByView(name: "Ana", distanceText: CloseBy.distanceText(meters: 6))
        .padding()
}

#Preview("Aproape, aproximativ") {
    CloseByView(name: "Ana", distanceText: CloseBy.distanceText(meters: 17))
        .padding()
}
