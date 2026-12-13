import Foundation

/// The texts of the offers section of the Anunțuri tab and of an offer's notification
/// (docs/DECISIONS.md, 112 and 113). Foundation only.
extension Strings {
    static let offersSection = "Oferte"
    static let offersFooter = "De la organizator. Dispar singure când expiră."
    /// "Expiră în 14:32" (minutes and seconds), "Expiră în 1:05:00" from one hour up.
    static func offerCountdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let clock = total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
        return "Expiră în \(clock)"
    }
    /// For VoiceOver: whole minutes, so it does not read every second. "expiră în 15 minute".
    static func offerCountdownSpoken(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded(.up))
        if minutes <= 1 { return "expiră în mai puțin de un minut" }
        return "expiră în \(minutes) \(minutes < 20 ? "minute" : "de minute")"
    }
    /// "pentru grupul tău (4)": the group is big enough.
    static func offerGroupFits(_ minimum: Int) -> String { "pentru grupul tău (\(minimum))" }
    /// "adu-ți prietenii: mai trebuie 2": the offer is for a bigger group than this one.
    static func offerGroupNeedsMore(_ missing: Int) -> String { "adu-ți prietenii: mai trebuie \(missing)" }
    static let offerShowOnMap = "Arată pe hartă"
    static let offerShowOnMapHint = "Deschide harta la locul ofertei"
    /// The notification: the title names the place, the body is the offer's text.
    static func offerNotificationTitle(place: String) -> String { "Ofertă lângă tine: \(place)" }
    static let offerNotificationTitleNoPlace = "Ofertă lângă tine"
}
