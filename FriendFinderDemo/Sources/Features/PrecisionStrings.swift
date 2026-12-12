import FriendFinderKit
import Foundation

/// Romanian text for precision finding (ultra-wideband, the last metres to a friend).
extension Strings {
    static let precisionSearching = "Caut cu precizie…"
    static let precisionHint = "Ține telefonul vertical și mișcă-l încet"
    static func precisionNextTo(name: String) -> String { "Ești lângă \(name)" }

    /// "1,2 m" under 10 m, whole metres above; the decimal comma is the Romanian one.
    static func precisionDistance(meters: Double) -> String {
        if meters >= 10 { return distance(meters: meters) }
        let text = max(0, meters).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "ro_RO")))
        return "\(text) m"
    }

    /// One plain sentence for why precise finding is not running.
    static func precisionUnavailable(_ reason: PrecisionUnavailableReason, name: String) -> String {
        switch reason {
        case .friendUnsupported:
            "Telefonul lui \(name) nu poate măsura distanța cu precizie."
        case .friendNotReachable:
            "Măsurarea precisă nu merge încă: apropiați-vă și țineți aplicația deschisă pe ambele telefoane."
        case .appInBackground:
            "Măsurarea precisă se oprește cât timp aplicația nu e în față."
        case .friendAppInBackground:
            "Măsurarea precisă așteaptă: aplicația lui \(name) nu e deschisă acum."
        case .sessionFailed:
            "Măsurarea precisă nu a pornit. Verifică în Configurări (Settings) dacă aplicația are voie să măsoare distanța până la alte telefoane."
        }
    }
}
