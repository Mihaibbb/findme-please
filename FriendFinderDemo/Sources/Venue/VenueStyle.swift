import SwiftUI
import UIKit

/// The venue's look, shared by the map, the radar and the 3D view.
///
/// An indigo family, because the crowd layer owns green-to-red (yellow, orange, plum) and the
/// friends' palette owns the rest; indigo reads on both the light and the dark map and sits beside
/// the crowd tints without being taken for one. Every tint is a fill at low opacity plus a stroke,
/// so the map under it stays readable.
enum VenueStyle {
    /// The building: stroke and name.
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(hue: 0.69, saturation: 0.45, brightness: 1.0, alpha: 1)
            : UIColor(hue: 0.69, saturation: 0.75, brightness: 0.62, alpha: 1)
    })
    /// Secondary text about the venue: legible on a material card in both styles.
    static let text = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(hue: 0.69, saturation: 0.35, brightness: 1.0, alpha: 1)
            : UIColor(hue: 0.69, saturation: 0.8, brightness: 0.55, alpha: 1)
    })

    /// The round badge behind a white symbol: dark enough for white in both styles.
    static let badge = Color(hue: 0.69, saturation: 0.7, brightness: 0.55)

    static let outlineFillOpacity = 0.10
    static let zoneFillOpacity = 0.26

    /// Hues of the halls, in file order; neighbours differ enough to tell apart, all stay violet-blue.
    private static let zoneHues: [CGFloat] = [0.68, 0.80, 0.54, 0.74, 0.62]

    static func zoneHue(index: Int) -> CGFloat { zoneHues[index % zoneHues.count] }

    static func zoneColor(index: Int) -> Color {
        Color(uiColor: zoneUIColor(index: index))
    }

    static func zoneUIColor(index: Int) -> UIColor {
        UIColor(hue: zoneHue(index: index), saturation: 0.62, brightness: 0.9, alpha: 1)
    }
}
