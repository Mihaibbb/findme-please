import SwiftUI

/// A large arrow rotated by `angleDegrees` (clockwise, 0 = up). With `showsNorthMarker`, a small
/// "N" sits at the top of the dial, because the arrow is then relative to north.
///
/// `angleDegrees` may wrap (for example -180..<180). The view keeps its own continuous angle and
/// moves it by the shortest way, so crossing the wrap point never spins the arrow round.
struct CompassArrow: View {
    let angleDegrees: Double
    var showsNorthMarker = false
    /// 1 for a fresh position, lower for a stale one.
    var opacity = 1.0

    @State private var unwrappedAngle: Double

    init(angleDegrees: Double, showsNorthMarker: Bool = false, opacity: Double = 1) {
        self.angleDegrees = angleDegrees
        self.showsNorthMarker = showsNorthMarker
        self.opacity = opacity
        _unwrappedAngle = State(initialValue: angleDegrees)
    }

    var body: some View {
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 4)
            if showsNorthMarker {
                Text(Strings.northMarker)
                    .font(.headline)
                    .foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.top, 8)
            }
            Image(systemName: "location.north.fill")
                .resizable()
                .scaledToFit()
                .padding(60)
                .foregroundStyle(.tint)
                .opacity(opacity)
                .rotationEffect(.degrees(unwrappedAngle))
                .animation(.easeOut(duration: 0.3), value: unwrappedAngle)
        }
        .onChange(of: angleDegrees) { _, new in
            unwrappedAngle = Self.unwrapped(previous: unwrappedAngle, next: new)
        }
    }

    /// `previous` moved by the shortest signed delta to reach the same direction as `next`.
    static func unwrapped(previous: Double, next: Double) -> Double {
        var delta = (next - previous).truncatingRemainder(dividingBy: 360)
        if delta >= 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        return previous + delta
    }
}

#Preview {
    CompassArrow(angleDegrees: 40, showsNorthMarker: true).frame(width: 240, height: 240)
}

#Preview("Poziție veche") {
    CompassArrow(angleDegrees: -150, opacity: 0.35).frame(width: 240, height: 240)
}
