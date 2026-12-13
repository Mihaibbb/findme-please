import SwiftUI

// The small pieces the phone's Regie pages share: the sections, the card, the card title, the
// "date demo" chip and the figure tile. Colours come from `ShellPalette` and `BrandTheme.active`,
// type from `FFFont`; nothing here knows a hex code. The layout follows `Tools/regie`
// (RegieStyle.swift, AnalyticsComponents.swift): black ground, near-black cards with a thin grey
// line, white type, one accent.

/// The sections of the phone's Regie, in the bar's order. The desktop has five (live, places,
/// groups, campaigns, announcements); the phone adds the map and the tools.
enum RegiePhoneSection: String, CaseIterable, Identifiable {
    case live, map, places, groups, campaigns, announcements, tools
    // INTEGRATOR: add `.traffic` ("Trafic") and `.sponsorReport` ("Raport sponsor") here, between
    // `.campaigns` and `.announcements`, once Sources/Organizer/Traffic/* is merged: one case
    // each, a title in `RegieStrings.title(of:)`, and a line in `RegieHomeScreen.page(for:)`.

    var id: String { rawValue }
}

enum RegieStrings {
    static func title(of section: RegiePhoneSection) -> String {
        switch section {
        case .live: "Live"
        case .map: "Hartă"
        case .places: "Locuri"
        case .groups: "Grupuri"
        case .campaigns: "Campanii"
        case .announcements: "Anunțuri"
        case .tools: "Unelte"
        }
    }

    static let screenTitle = "Regie"
    static let dayPicker = "Ziua"
    static let sections = "Secțiunile Regiei"

    // Hartă
    static let mapTitle = "Harta aglomerației"
    static let mapNote = "Harta cu puncte și simularea rețelei fără semnal se deschide pe tot ecranul."

    // Locuri
    static let editPlaces = "Editează locurile"
    static let placesNote = "Adaugi, modifici sau ștergi locurile din lista telefoanelor."

    // Campanii
    static let rateBarsTitle = AnalyticsStrings.comparisonTitle

    // Anunțuri
    static let composeAnnouncement = "Compune un anunț"
    static let announcementsInForce = "Anunțuri în vigoare pe acest telefon"

    // Unelte
    static let toolsNote = "Tot ce făcea panoul organizatorului: anunțuri cu tipare, oferte și schimbare de program, editorul de locuri și numerele serverului."
    static let toolAnnouncements = "Anunțuri, tipare și oferte"
    static let toolAnnouncementsDetail = "Compunere, schimbare de program, oferte"
    static let toolPlaces = "Editorul de locuri"
    static let toolPlacesDetail = "Adaugă, modifică, șterge"
    static let toolDashboard = "Panoul serverului"
    static let toolDashboardDetail = "Numere de la server, Bluetooth, blocare"
}

// MARK: - Card

/// A page card: #111111 with the #303030 line, 16 pt inside, full width.
struct RegieCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .shellCard(radius: 20, fill: ShellPalette.cardLow)
    }
}

/// A card's title row: the title in the heading role, the quiet line under it.
struct RegieCardTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .ffHeading(17, uppercase: false)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The amber "DATE DEMO" chip every numbers page carries (the desktop's `DemoTag`).
struct RegieDemoChip: View {
    private static let amber = BrandTheme.color(hex: "#FFB84D")

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "testtube.2").accessibilityHidden(true)
            Text(AnalyticsStrings.demoTag).ffLabel(large: true)
        }
        .fontWeight(.bold)
        .foregroundStyle(Self.amber)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Self.amber.opacity(0.16)))
        .overlay(Capsule().strokeBorder(Self.amber.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AnalyticsStrings.demoTagLong)
    }
}

/// A figure with its label (the desktop's `StatCard`): mono label, big number, one caption.
struct RegieStat: View {
    let label: String
    let value: String
    var caption: String?
    var numberSize: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).ffLabel().foregroundStyle(ShellPalette.onHeroSecondary)
            Text(value)
                .ffNumeric(numberSize)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let caption {
                Text(caption).font(.footnote).foregroundStyle(ShellPalette.onHeroSecondary).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The one filled button of a page: the theme's primary, its own label colour on it.
struct RegiePrimaryButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .ffHeading(15, uppercase: false)
                .foregroundStyle(ShellPalette.onAccent)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(ShellPalette.accentFill, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

/// A quiet button: white on a raised grey, with the hairline.
struct RegieSecondaryButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .ffHeading(15, uppercase: false)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(ShellPalette.card, in: Capsule())
                .overlay(Capsule().strokeBorder(ShellPalette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// The symbol of a kind of place (the desktop's `Image.place`).
func regiePlaceSymbol(_ kind: PlaceKind) -> String {
    switch kind {
    case .stage: "music.mic"
    case .food: "fork.knife"
    case .bar: "wineglass"
    case .toilets: "figure.stand"
    case .medical: "cross.case"
    case .entrance: "door.left.hand.open"
    }
}
