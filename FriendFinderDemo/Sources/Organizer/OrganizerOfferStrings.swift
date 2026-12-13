import Foundation

/// The Romanian texts of the organizer's offer template. Foundation only.
enum OrganizerOfferStrings {
    static let presetOffer = "Ofertă"
    static let presetOfferHint = "Alegi locul, textul și cât ține oferta"

    static let presetSponsor = "Ofertă sponsor"
    static let presetSponsorHint = "Un partener trimite o ofertă celor care trec pe lângă standul lui. Pornește de la un exemplu"
    /// The text of the example, in the convention of `OfferText.partnerPrefix`.
    static let sponsorExampleText = "Meniu crispy cu 50% reducere la Cartofiserie."
    static let sponsorPlace = "Food court"
    static let sponsorNote = "Partenerul din text e un exemplu: pune numele partenerului tău."
    static let partnerTag = "Reclamă · partener"

    static let section = "Ofertă nouă"
    static let footer = "Oferta pleacă ca un anunț semnat. Telefoanele o arată în secțiunea Oferte cât ține valabilitatea. Doar cine e aproape de loc primește și o notificare, cel mult trei pe oră."
    static let placeLabel = "Loc"
    static let placeNone = "Fără loc anume"
    static let placeCustom = "Alt loc, scris de mine"
    static let placeCustomPlaceholder = "Standul de la intrare"
    static let placeCustomLabel = "Numele locului"
    static func placeCustomRemaining(_ bytes: Int) -> String {
        bytes >= 0
            ? "Încap încă \(OrganizerStrings.plural(bytes, one: "literă", few: "litere"))"
            : "Prea lung cu \(OrganizerStrings.plural(-bytes, one: "literă", few: "litere"))"
    }
    static let placeCustomNote = "Fără «;». Literele cu diacritice se numără drept două."
    static let placeVenueNote = "Doar locurile din sală, cu poziția lor, pot trimite o notificare celor din apropiere."
    static let textLabel = "Textul ofertei"
    static let textPlaceholder = "Ce oferi, de exemplu: 2 la 1 la bere"
    static let validityLabel = "Ține"
    static let groupToggle = "Pentru grup"
    static let groupToggleHint = "Oferta e pentru un grup din aplicație, de o anumită mărime"
    static func groupMinimum(_ count: Int) -> String {
        "Cel puțin \(OrganizerStrings.plural(count, one: "persoană", few: "persoane"))"
    }
    static let leaveOffer = "Renunț la ofertă"
    static let leaveOfferHint = "Te întorci la anunțul obișnuit"
    static let previewNote = "Așa o vede cineva din grup și din apropiere."

    static let sendConfirmTitle = "Trimiți oferta tuturor?"
    static func capLeft(_ count: Int) -> String {
        "Mai poți trimite \(OrganizerStrings.plural(count, one: "ofertă", few: "oferte")) în ora aceasta (cel mult 4 pe oră)."
    }
    static func capReached(next: Date) -> String {
        "Ai trimis 4 oferte în ultima oră, cât e limita. Următoarea poate pleca la \(OrganizerStrings.clock(next))."
    }
}
