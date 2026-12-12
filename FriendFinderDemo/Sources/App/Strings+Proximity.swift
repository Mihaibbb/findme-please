import FriendFinderKit
import Foundation

/// The texts for the Bluetooth signal as a distance (docs/DECISIONS.md, entry 65) and for a
/// position borrowed from a friend (entry 66). Gender-neutral about friends.
extension Strings {
    /// The band in words, in place of a GPS distance the band contradicts.
    static func proximityWords(_ band: ProximityBand) -> String {
        switch band {
        case .touching: "lângă tine"
        case .veryClose: "la 1–3 m"
        case .close: "la câțiva metri"
        case .near: "aproape, sub 20 m"
        case .inRange: "în zonă"
        }
    }

    /// After "Primită prin": the distance on screen comes from the Bluetooth signal.
    static let sourceProximity = "Bluetooth (semnal)"
    static var cardSourceProximity: String { "\(sourceLabel) \(sourceProximity)" }

    /// The line under the ring of the friend compass when the Bluetooth signal says the friend is near.
    static let proximityExplanation = "Bluetooth arată doar cât de aproape, nu și în ce direcție. Uită-te în jur sau apasă «Vino la mine»."

    /// My own position is a friend's: "poziție aproximativă, de la Ana".
    static func borrowedPositionNote(from name: String?) -> String {
        guard let name, !name.isEmpty else { return "poziție aproximativă, de la cineva din apropiere" }
        return "poziție aproximativă, de la \(name)"
    }

    /// The short label under my dot while the position is borrowed.
    static let meMarkerApproximate = "Tu · aprox."
    static func meMarkerApproximateLabel(note: String) -> String { "\(meMarkerLabel), \(note)" }
}
