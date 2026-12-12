import SwiftUI

/// A large arrow rotated by `angleDegrees` (clockwise, 0 = up). With `showsNorthMarker`, a small
/// "N" sits at the top of the dial, because the arrow is then relative to north.
struct CompassArrow: View {
    let angleDegrees: Double
    var showsNorthMarker = false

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
                .rotationEffect(.degrees(angleDegrees))
                .animation(.easeOut(duration: 0.3), value: angleDegrees)
        }
    }
}

#Preview {
    CompassArrow(angleDegrees: 40, showsNorthMarker: true).frame(width: 240, height: 240)
}
