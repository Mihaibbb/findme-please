import Foundation

/// Words of the Live Activity (lock screen and Dynamic Island) that the app decides. The words
/// the widget extension draws itself are in `Widgets/WidgetStrings.swift`.
extension Strings {
    /// The "…" menu row that turns the Live Activity off.
    static let liveSearchSetting = "Arată căutarea pe ecranul blocat și în Dynamic Island"

    /// The direction in words, to the eight points, for an activity that has no arrow (the phone
    /// gives no heading): "spre nord-est".
    static func liveSearchCompassWord(bearing: Double) -> String {
        let points = [
            "spre nord", "spre nord-est", "spre est", "spre sud-est",
            "spre sud", "spre sud-vest", "spre vest", "spre nord-vest",
        ]
        let normalized = bearing.truncatingRemainder(dividingBy: 360)
        let positive = normalized < 0 ? normalized + 360 : normalized
        return points[Int((positive + 22.5) / 45) % 8]
    }

    /// Under the GPS limit an arrow would be noise; the activity says so instead.
    static let liveSearchCloseBy = "foarte aproape"
    static let liveSearchNoPosition = "fără poziție"
    static let liveSearchPaused = "în pauză"
}
