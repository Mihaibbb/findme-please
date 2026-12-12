import Foundation

/// The texts of the map's heading-up button, kept apart from `Strings.swift`.
extension Strings {
    static let headingUpLabel = "Rotește harta după telefon"
    static let headingUpOn = "pornit"
    static let headingUpOff = "oprit"
    static let headingUpHint = "Harta se întoarce în direcția în care ține telefonul. Se oprește singură dacă telefonul nu mai știe încotro e orientat."
    static let headingUpUnavailable = "Telefonul nu știe încotro e orientat."

    /// A bubble that stands for friends whose discs overlap.
    static func friendClusterLabel(count: Int) -> String { "\(count) prieteni aproape unul de altul" }
    static let friendClusterHint = "Atinge ca să-i vezi pe rând."
}
