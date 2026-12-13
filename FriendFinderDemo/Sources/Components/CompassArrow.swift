import FriendFinderKit
import SwiftUI

/// A large arrow toward a target, over a compass rose.
///
/// - `bearing`: degrees clockwise from north, from me to the target.
/// - `heading`: where the top of the phone points, degrees clockwise from north, the filtered and
///   continuous angle of `HeadingState.continuous`; `nil` when the phone gives none.
///
/// With a heading, the arrow turns by bearing minus heading and the rose by minus heading, on
/// every new heading value, so the person sees the screen react the moment they turn, even when
/// the target is far and the arrow hardly moves. Without one, the rose stands still with "N" at the
/// top and the arrow shows the bearing, relative to north; the caller says so in words.
///
/// Both angles are kept continuous and moved the shortest way (`HeadingFilter.unwrapped`), so
/// crossing north never spins anything round, whichever form of the heading arrives.
struct CompassArrow: View {
    let bearing: Double
    let heading: Double?
    /// 1 for a fresh position, lower for a stale one. Dims the arrow, not the rose.
    var opacity = 1.0
    /// False for a reading that is relative to the phone (ultra-wideband): north is unknown there,
    /// so no rose, and no "N", may be drawn.
    var showsRose = true

    @State private var arrowAngle: Double
    @State private var roseAngle: Double

    init(bearing: Double, heading: Double?, opacity: Double = 1, showsRose: Bool = true) {
        self.bearing = bearing
        self.heading = heading
        self.opacity = opacity
        self.showsRose = showsRose
        _arrowAngle = State(initialValue: Self.arrowTarget(bearing: bearing, heading: heading))
        _roseAngle = State(initialValue: Self.roseTarget(heading: heading))
    }

    /// The arrow's angle on screen, clockwise from straight up, in -180..<180.
    static func arrowTarget(bearing: Double, heading: Double?) -> Double {
        Geo.relativeAngle(bearing: bearing, heading: heading ?? 0)
    }

    /// The rose's angle on screen: north is where the phone's top is not pointing.
    static func roseTarget(heading: Double?) -> Double {
        -(heading ?? 0)
    }

    var body: some View {
        // Proportions of the 240 pt compass, so the same view also works small, on the cards.
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                if showsRose {
                    CompassRose(side: side, angle: roseAngle)
                }
                Image(systemName: "location.north.fill")
                    .resizable()
                    .scaledToFit()
                    .padding(side * 0.27)
                    .foregroundStyle(.tint)
                    .opacity(opacity)
                    .shadow(color: .black.opacity(0.15), radius: side / 80, y: 1)
                    .rotationEffect(.degrees(arrowAngle))
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Short, so a stream of heading values reads as a smooth turn and never lags behind it.
        .animation(.easeOut(duration: 0.2), value: arrowAngle)
        .animation(.easeOut(duration: 0.2), value: roseAngle)
        .onChange(of: Self.arrowTarget(bearing: bearing, heading: heading)) { _, new in
            arrowAngle = Self.unwrapped(previous: arrowAngle, next: new)
        }
        .onChange(of: Self.roseTarget(heading: heading)) { _, new in
            roseAngle = Self.unwrapped(previous: roseAngle, next: new)
        }
    }

    /// `previous` moved by the shortest signed delta to reach the same direction as `next`.
    static func unwrapped(previous: Double, next: Double) -> Double {
        HeadingFilter.unwrapped(previous: previous, next: next)
    }
}

/// The dial: a ring with a tick every 30 degrees, longer at the four cardinal points, and the
/// letters N, E, S, V, which stay upright while the dial turns. "N" is red, as on a real compass.
/// Below 120 pt only the ticks and "N" are drawn.
private struct CompassRose: View {
    let side: CGFloat
    /// Degrees clockwise.
    let angle: Double

    private var showsAllLetters: Bool { side >= 120 }

    private static let ringColor = Color.gray.opacity(0.6)
    private static let tickColor = Color.gray.opacity(0.85)

    var body: some View {
        ZStack {
            // Plain greys, not `.secondary`: that hierarchical style disappears on the cards'
            // material while the dial turns, leaving only the red "N".
            Circle().stroke(Self.ringColor, lineWidth: max(1.5, side / 80))
            ForEach(0..<12, id: \.self) { index in
                let cardinal = index % 3 == 0
                Capsule()
                    .fill(index == 0 ? Color.red : Self.tickColor)
                    .frame(width: max(1.5, side / (cardinal ? 80 : 140)), height: side * (cardinal ? 0.07 : 0.04))
                    .offset(y: -side / 2 + side * (cardinal ? 0.035 : 0.02) + max(1.5, side / 80))
                    .rotationEffect(.degrees(Double(index) * 30))
            }
            letter(Strings.northMarker, at: 0, color: .red)
            if showsAllLetters {
                letter(Strings.eastMarker, at: 90, color: Self.tickColor)
                letter(Strings.southMarker, at: 180, color: Self.tickColor)
                letter(Strings.westMarker, at: 270, color: Self.tickColor)
            }
        }
        .frame(width: side, height: side)
        .rotationEffect(.degrees(angle))
        .accessibilityHidden(true)
    }

    private func letter(_ text: String, at degrees: Double, color: Color) -> some View {
        Text(text)
            .font(.system(size: max(8, side * 0.075), weight: .bold, design: .rounded))
            .foregroundStyle(color)
            // Upright on screen whatever the dial's angle.
            .rotationEffect(.degrees(-angle - degrees))
            .offset(y: -side / 2 + side * (showsAllLetters ? 0.15 : 0.2))
            .rotationEffect(.degrees(degrees))
    }
}

#Preview {
    CompassArrow(bearing: 70, heading: 30).frame(width: 240, height: 240).padding()
}

#Preview("Fără busolă") {
    CompassArrow(bearing: 120, heading: nil).frame(width: 240, height: 240).padding()
}

#Preview("Mică") {
    HStack(spacing: 20) {
        CompassArrow(bearing: 120, heading: 200).frame(width: 56, height: 56)
        CompassArrow(bearing: 120, heading: nil).frame(width: 44, height: 44)
    }
}

#Preview("Poziție veche") {
    CompassArrow(bearing: 210, heading: 0, opacity: 0.35).frame(width: 240, height: 240)
}
