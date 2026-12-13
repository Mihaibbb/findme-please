import Foundation

/// The sidebar of the window.
public enum RegieSection: String, CaseIterable, Identifiable, Sendable {
    case live, places, groups, campaigns, announcements

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .live: return "Live"
        case .places: return "Locuri"
        case .groups: return "Grupuri"
        case .campaigns: return "Campanii"
        case .announcements: return "Anunțuri"
        }
    }

    /// The tables this section can export; none for the announcements.
    public var exports: [CSVTable] {
        switch self {
        case .live: return [.curve, .heat]
        case .places: return [.places, .flows]
        case .groups: return [.groups]
        case .campaigns: return [.campaigns]
        case .announcements: return []
        }
    }

    /// Whether the section shows the numbers of a data set (and so must say "date demo").
    public var showsAnalytics: Bool { self != .announcements }
}
