import Foundation

/// Romanian text for the meeting point ("Ne vedem aici").
extension Strings {
    static let meetingTitle = "Punct de întâlnire"
    static let meetingSheetTitle = "Ne vedem aici"
    static let meetingNamePlaceholder = "Nume (opțional)"
    /// Under the name field, while the person types. The limit is in bytes, not letters.
    static func meetingBytes(used: Int, limit: Int) -> String { "\(used) din \(limit) de octeți" }
    static let meetingBytesHint = "Diacriticele ocupă câte 2 octeți."
    static let meetingSet = "Pune punctul"
    static let meetingMenuRow = "Pune punct de întâlnire aici"
    static let meetingNoPosition = "Încă nu îți știm poziția, așa că nu putem pune punctul aici."

    static let meetingSetByMe = "pus de tine"
    static let meetingSetByUnknown = "pus de un prieten"
    static func meetingSetBy(name: String) -> String { "pus de \(name)" }

    static let meetingDelete = "Șterge punctul"
    static let meetingDeleteTitle = "Ștergi punctul de întâlnire?"
    static let meetingDeleteMessage = "Dispare de pe harta tuturor din grup."
    static let meetingGone = "Punctul de întâlnire nu mai există."
    static let meetingNoMyPosition = "Încă nu îți știm poziția, așa că nu putem arăta încotro e punctul."
    static let meetingNear = "Punctul de întâlnire e aproape."
    static func meetingFlagLabel(name: String?) -> String {
        guard let name else { return meetingTitle }
        return "\(meetingTitle), \(name)"
    }
}
