import Foundation

/// The texts of the place list's filter and sort, kept apart from `Strings.swift`.
extension Strings {
    static let placeFilterAll = "Toate"
    static let placeFilterLabel = "Categorie"
    static let placeSortLabel = "Ordinea locurilor"
    static let placeSortNearest = "Aproape"
    static let placeSortFreest = "Mai liber"
    /// The VoiceOver value of a chip.
    static func placeFilterChipLabel(_ name: String, count: Int) -> String { "\(name), \(count)" }
}
