import Foundation

/// The host festival's name as the person's recap shows it: in the footer band of every shared
/// image and in the caption that travels with it. Type only, no logo: the host's own logo goes
/// in the `ShellSlot` artwork of the shell, not in a shared image. The host picks a preset (or
/// builds its own) and gives it to `FindMeConfiguration`.
struct FestivalBrand: Equatable, Sendable {
    /// In display type on the shared image ("NIBIRU", "Beach, Please!").
    var festivalName: String
    /// Written in the caption of the share and printed on the image ("#NIBIRU").
    var shareHashtag: String
    /// The edition printed large on the recap's cover ("2026").
    var edition = "2026"
    /// Names (without ".jpg") of the festival's photos, one per role of the recap cards, and the
    /// credit printed on a card that shows one ("Foto: nibiru.net"). The files are the host's own
    /// and are looked up in the app bundle; a missing file makes the card draw its pattern.
    var photos = Photos()
    var photoCredit = ""

    struct Photos: Equatable, Sendable {
        var cover = ""
        var number = ""
        var place = ""
        var group = ""
        var presale = ""
    }

    /// The hashtag with its "#", even when the host wrote it without.
    var hashtag: String {
        let trimmed = shareHashtag.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("#") || trimmed.isEmpty ? trimmed : "#" + trimmed
    }

    /// The name the way a host app names itself in running text ("Nibiru", "Beach, Please!").
    var displayName: String { festivalName.capitalized }

    /// The brand of the theme the app runs in (`-FFTheme`).
    static var active: FestivalBrand { BrandTheme.active.festival }

    static let nibiru = FestivalBrand(
        festivalName: "NIBIRU", shareHashtag: "#NIBIRU",
        photos: .init(cover: "promenada-golden-hour", number: "arena-drone", place: "retrograde-crowd",
                      group: "night-drummers", presale: "gate"),
        photoCredit: "Foto: nibiru.net")
    static let beachPlease = FestivalBrand(
        festivalName: "Beach, Please!", shareHashtag: "#BeachPlease",
        photos: .init(cover: "fireworks", number: "stage-crowd", place: "public",
                      group: "foods-day", presale: "main-stage-night"),
        photoCredit: "Foto: beach-please.ro")
}
