import FriendFinderKit
import Foundation

/// A venue (a building with halls) as a plain data file: the outline, the halls inside it and a
/// few points such as the car entrance. HALO Events Center is the first file; any other venue is
/// one more `*.json` file in `Venue/Resources`, with no code change.
///
/// Coordinates in the file are `[latitude, longitude]`. The outline can be a real footprint while
/// the halls are an estimate (`estimated`); correcting a hall means editing its `polygon`.
struct VenuePlan: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// What the radar's edge arrow says ("HALO"); the name when the file gives none.
    let shortName: String?
    let subtitle: String
    let address: String
    let center: VenuePoint
    /// The building's height, in metres.
    let heightMeters: Double
    let outline: [VenuePoint]
    /// Where the outline comes from; shown as a credit.
    let outlineSource: String?
    let zones: [Zone]
    let points: [Point]
    let notes: String?

    struct Zone: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let areaSquareMeters: Double
        let capacity: Int
        let heightMeters: Double
        let polygon: [VenuePoint]
        /// Where the name is written.
        let label: VenuePoint
        /// The place of this hall inside the building is a guess, not a surveyed fact.
        let estimated: Bool
    }

    /// A marker outside the halls: where cars enter, where they park.
    struct Point: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let kind: Kind
        let name: String
        let coordinate: VenuePoint

        enum Kind: String, Codable, Sendable {
            case carAccess
            case parking
            /// A kind this version does not know: drawn as a plain pin rather than refused.
            case other

            init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                self = Kind(rawValue: raw) ?? .other
            }

            var symbol: String {
                switch self {
                case .carAccess: "car.fill"
                case .parking: "parkingsign"
                case .other: "mappin"
                }
            }
        }
    }

    var displayShortName: String { shortName ?? name }
    var centerCoordinate: Coordinate { center.coordinate }
    var outlineCoordinates: [Coordinate] { outline.map(\.coordinate) }
}

/// A position in a venue file: a two-number array, `[latitude, longitude]`.
struct VenuePoint: Codable, Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        latitude = try container.decode(Double.self)
        longitude = try container.decode(Double.self)
        guard container.isAtEnd else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "A position has exactly two numbers")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(latitude)
        try container.encode(longitude)
    }

    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }

    var isInRange: Bool {
        latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180
    }
}

extension VenuePlan {
    /// The first thing wrong with the plan, in words that carry no coordinates; `nil` when it is usable.
    func problem() -> String? {
        guard !id.isEmpty, !name.isEmpty else { return "a plan needs an id and a name" }
        guard center.isInRange else { return "the centre is out of range" }
        guard heightMeters.isFinite, heightMeters > 0 else { return "the building height must be positive" }
        guard outline.count >= 3 else { return "the outline needs at least 3 points" }
        guard outline.allSatisfy(\.isInRange) else { return "the outline has a point out of range" }
        var zoneIDs = Set<String>()
        for zone in zones {
            guard !zone.id.isEmpty, zoneIDs.insert(zone.id).inserted else { return "zone ids must be unique and not empty" }
            guard zone.polygon.count >= 3 else { return "zone \(zone.id) needs at least 3 points" }
            guard zone.polygon.allSatisfy(\.isInRange), zone.label.isInRange else { return "zone \(zone.id) has a point out of range" }
            guard zone.heightMeters.isFinite, zone.heightMeters > 0 else { return "zone \(zone.id) needs a positive height" }
        }
        var pointIDs = Set<String>()
        for point in points {
            guard !point.id.isEmpty, pointIDs.insert(point.id).inserted else { return "point ids must be unique and not empty" }
            guard point.coordinate.isInRange else { return "point \(point.id) is out of range" }
        }
        return nil
    }
}
