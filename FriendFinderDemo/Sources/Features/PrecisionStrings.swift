import FriendFinderKit
import Foundation

/// Romanian text for precision finding (ultra-wideband, the last metres to a friend).
extension Strings {
    /// Under the arrow when the direction needs the phone held upright and moved slowly.
    static let precisionHint = "Ține telefonul vertical și mișcă-l încet ca să apară direcția."
    /// Instead of the distance, closer than half a metre.
    static func precisionNextTo(name: String) -> String { "Ești lângă \(name)" }

    /// One quiet line about ultra-wideband ranging: searching, measuring, or why it cannot.
    /// `nil` when there is nothing worth saying (no radio, or the app is in the background).
    static func precisionNote(_ availability: PrecisionAvailability, reading: PrecisionReading?) -> String? {
        switch availability {
        case .unsupported:
            return nil
        case .searching:
            return "Caut cu precizie… ține telefoanele aproape, cu aplicația deschisă."
        case .ranging:
            if reading?.directionDegrees != nil { return "Măsurare precisă (UWB)." }
            if reading?.directionNeedsCamera == true {
                return "Măsurare precisă (UWB). Pentru direcție, ține telefonul vertical și mișcă-l încet."
            }
            return "Măsurare precisă (UWB), doar distanță."
        case .unavailable(let reason):
            switch reason {
            case .friendUnsupported: return "Telefonul celuilalt nu are măsurare precisă."
            case .friendNotReachable: return "Măsurare precisă: celălalt telefon nu răspunde încă."
            case .appInBackground: return nil
            case .friendAppInBackground: return "Măsurare precisă: celălalt trebuie să aibă aplicația deschisă."
            case .sessionFailed: return "Măsurarea precisă nu a pornit. Verifică permisiunea „Interacțiuni în apropiere”."
            }
        }
    }
}
