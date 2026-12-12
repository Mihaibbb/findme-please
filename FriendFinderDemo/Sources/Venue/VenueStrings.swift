import Foundation

/// The venue feature's texts, kept out of `Strings.swift` so that file stays as it is.
extension Strings {
    // Friend lines
    static func venueInZone(_ zone: String) -> String { "În \(zone)" }
    static func venueProbablyInZone(_ zone: String) -> String { "Probabil în \(zone)" }
    static func venueAt(_ venue: String) -> String { "La \(venue)" }

    // Map
    static func venueFlyLabel(_ venue: String) -> String { "Arată \(venue) pe hartă, în 3D" }
    static func venueZoneLabel(zone: String, estimated: Bool) -> String {
        estimated ? "\(zone), poziție estimată în clădire" : zone
    }
    static func venueEdge(name: String, meters: Double) -> String { "\(name) · \(distance(meters: meters))" }
    static func venueEdgeLabel(name: String, meters: Double) -> String { "\(name) este la \(distance(meters: meters)), în această direcție" }
    static func venueRadarLabel(_ venue: String) -> String { "Clădirea \(venue)" }

    // 3D view
    static let venue3D = "Vedere 3D"
    static let venue3DHint = "Rotești cu un deget, apropii cu două degete."
    static let venueIndoorApproximate = "Poziția în interior e aproximativă"
    static let venueZonesEstimated = "Amplasarea sălilor în clădire e estimată"
    static func venue3DLabel(_ venue: String) -> String { "\(venue), vedere 3D" }
    static let venueNorth = "N"
    static let venueMeMarker = "Tu"

    // Credit
    static let venueCredit = "© OpenStreetMap"
    static let venueCreditTitle = "Planul sălii"
    static let venueCreditDetail = "Conturul clădirii: © OpenStreetMap contributors (ODbL). Amplasarea sălilor e estimată."
}
