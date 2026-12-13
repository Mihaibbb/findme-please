import SwiftUI
import UIKit

/// The venue's look, shared by the map, the radar and the 3D view.
///
/// White and grey, as the rest of the Nibiru look: the crowd layer owns green-to-red and the
/// friends' palette owns the rest, so the venue takes no hue at all and is not taken for either.
/// Every tint is a fill at low opacity plus a stroke, so the map under it stays readable.
enum VenueStyle {
    /// The building: stroke and name.
    static let accent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 0.95, alpha: 1)
            : UIColor(white: 0.25, alpha: 1)
    })
    /// Secondary text about the venue: legible on a material card in both styles.
    static let text = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 1)
            : UIColor(white: 0.15, alpha: 1)
    })

    /// The round badge behind a white symbol: dark enough for white in both styles.
    static let badge = Color(white: 0.2)

    static let outlineFillOpacity = 0.10
    static let zoneFillOpacity = 0.26

    /// Greys of the halls on the maps, in file order (white text stays above 4.5:1 on each).
    private static let zoneGreys: [CGFloat] = [0.46, 0.34, 0.42, 0.30, 0.38]

    /// Hues of the halls in the 3D building's roofs (pale, low saturation), in file order.
    private static let zoneHues: [CGFloat] = [0.68, 0.80, 0.54, 0.74, 0.62]

    static func zoneHue(index: Int) -> CGFloat { zoneHues[index % zoneHues.count] }

    static func zoneColor(index: Int) -> Color {
        Color(uiColor: zoneUIColor(index: index))
    }

    static func zoneUIColor(index: Int) -> UIColor {
        UIColor(white: zoneGreys[index % zoneGreys.count], alpha: 1)
    }
}
