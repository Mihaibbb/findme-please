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

    /// The hashtag with its "#", even when the host wrote it without.
    var hashtag: String {
        let trimmed = shareHashtag.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("#") || trimmed.isEmpty ? trimmed : "#" + trimmed
    }

    /// The name the way a host app names itself in running text ("Nibiru", "Beach, Please!").
    var displayName: String { festivalName.capitalized }

    /// The brand of the theme the app runs in (`-FFTheme`).
    static var active: FestivalBrand { BrandTheme.active.festival }

    static let nibiru = FestivalBrand(festivalName: "NIBIRU", shareHashtag: "#NIBIRU")
    static let beachPlease = FestivalBrand(festivalName: "Beach, Please!", shareHashtag: "#BeachPlease")
}
