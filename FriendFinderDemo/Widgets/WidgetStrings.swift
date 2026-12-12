import Foundation

/// The words the Live Activity draws itself, in Romanian. The words the app decides (the
/// direction, "foarte aproape") arrive in `FriendSearchAttributes.ContentState.compassWord`.
enum WidgetStrings {
    static let staleFix = "poziție veche"
    static let seen = "a văzut anunțul"
    static let precise = "măsurat precis"
    static let noDistance = "–"
    static let fallbackInitial = "?"

    /// "poziție de acum 20 s", "poziție de acum 4 min".
    static func fixAge(seconds: Int) -> String {
        let s = max(0, seconds)
        if s < 60 { return "poziție de acum \(s) s" }
        if s < 3600 { return "poziție de acum \(s / 60) min" }
        return "poziție de acum \(s / 3600) h"
    }

    /// "140 m" below a kilometre, "1,2 km" above, with the Romanian decimal comma whatever the
    /// phone's language. The same wording as the app's `Strings.distance(meters:)`.
    static func distance(meters: Double) -> String {
        if meters < 1000 { return "\(Int(meters.rounded())) m" }
        let km = (meters / 100).rounded() / 10
        return km.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ro_RO"))) + " km"
    }

    /// The friend's initial for the badge.
    static func initial(of name: String) -> String {
        name.first.map { String($0).uppercased() } ?? fallbackInitial
    }
}
