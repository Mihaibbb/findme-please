import Foundation

/// Romanian text for the meeting point ("Ne vedem aici").
extension Strings {
    static let meetingTitle = "Punct de întâlnire"
    static let meetingNamePlaceholder = "De exemplu: La intrare"
    static let meetingNameFieldLabel = "Numele punctului de întâlnire, opțional"
    static let meetingNameLong = "Numele e destul de lung."
    static let meetingSuggestions = ["La intrare", "La bar", "La scenă", "La toalete", "La mașină"]
    static func meetingSuggestionLabel(_ name: String) -> String { "Sugestie: \(name)" }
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
