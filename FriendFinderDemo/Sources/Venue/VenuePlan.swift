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
    /// The gates and doors, as `source` says either surveyed (OpenStreetMap) or estimated.
    let entrances: [Entrance]?
    /// The venue's own places (stages, bars, food, toilets, medical, entrances) for the demo: they
    /// work offline and are versioned with the file. The organizer's places are added on top.
    let places: [DemoPlaceSpec]?
    /// The walkable graph the routing lane reads; see `PathGraph`.
    let paths: PathGraph?
    /// Car parks, for drawing.
    let parking: [ParkingArea]?
    /// Roads and alleys, for drawing.
    let roads: [Road]?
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

    /// Where a node, a polygon or a place comes from: `osm` is read from OpenStreetMap
    /// (ODbL), `estimat` is a plausible guess. A word this version does not know counts as estimated.
    enum Source: String, Codable, Sendable {
        case osm
        case estimated = "estimat"

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Source(rawValue: raw) ?? .estimated
        }
    }

    struct Entrance: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        /// `main`, `service` or `gate`; any other word is drawn like a gate.
        let kind: String
        let coordinate: VenuePoint
        let source: Source
        /// The OpenStreetMap node, when `source` is `osm`.
        let osmNode: String?
    }

    /// A place of the demo venue. `category` is a `PlaceCategory` raw value (`other` when unknown).
    struct DemoPlaceSpec: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let category: String
        let coordinate: VenuePoint
        let radius: Int
        /// How many anonymous phones the demo says are there on average; the live number moves around it.
        let demoCount: Int
        let source: Source
    }

    /// The walkable graph of the venue: nodes with coordinates and the edges between them.
    ///
    /// For the routing lane: a route is a shortest path over `edges`, each as long as the straight
    /// line between its two nodes (`VenueGeometry` has the distance). A node with a `ref` stands for
    /// the entrance, hall (zone id) or place with that id: start and end a route at the node of the
    /// thing you look for. Edges go both ways. `indoor` edges join halls and the places inside them,
    /// `alley` edges are service roads from OpenStreetMap, `footpath` and `road-crossing` edges are
    /// estimated links over open ground. The graph is one connected component (checked by
    /// `scripts/validate_venue.py`). It is not drawn by this lane.
    struct PathGraph: Codable, Equatable, Sendable {
        let nodes: [Node]
        let edges: [Edge]

        struct Node: Codable, Identifiable, Equatable, Sendable {
            let id: String
            let at: VenuePoint
            let ref: String?
        }

        struct Edge: Codable, Equatable, Sendable {
            let from: String
            let to: String
            let kind: Kind
            let source: Source

            enum Kind: String, Codable, Sendable {
                case alley
                case footpath
                case indoor
                case roadCrossing = "road-crossing"
                /// A kind this version does not know: walkable like a footpath.
                case other

                init(from decoder: Decoder) throws {
                    let raw = try decoder.singleValueContainer().decode(String.self)
                    self = Kind(rawValue: raw) ?? .other
                }
            }
        }
    }

    struct ParkingArea: Codable, Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let capacity: Int?
        let polygon: [VenuePoint]
        let source: Source
    }

    struct Road: Codable, Identifiable, Equatable, Sendable {
        let id: String
        /// `service`, `tertiary`, ...: how wide to draw it.
        let kind: String
        let name: String?
        let line: [VenuePoint]
        let source: Source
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
        if let problem = mappedDataProblem() { return problem }
        return nil
    }

    /// The first thing wrong with the optional map keys, never with a coordinate in the words.
    private func mappedDataProblem() -> String? {
        var entranceIDs = Set<String>()
        for entrance in entrances ?? [] {
            guard !entrance.id.isEmpty, entranceIDs.insert(entrance.id).inserted else { return "entrance ids must be unique and not empty" }
            guard entrance.coordinate.isInRange else { return "entrance \(entrance.id) is out of range" }
        }
        var placeIDs = Set<String>()
        for place in places ?? [] {
            guard !place.id.isEmpty, placeIDs.insert(place.id).inserted else { return "place ids must be unique and not empty" }
            guard place.coordinate.isInRange else { return "place \(place.id) is out of range" }
            guard (1...60).contains(place.name.trimmingCharacters(in: .whitespaces).count) else { return "place \(place.id) needs a name of 1 to 60 characters" }
            guard (10...500).contains(place.radius) else { return "place \(place.id) needs a radius of 10 to 500 m" }
            guard place.demoCount >= 0 else { return "place \(place.id) has a negative count" }
        }
        if let paths {
            var nodeIDs = Set<String>()
            for node in paths.nodes {
                guard !node.id.isEmpty, nodeIDs.insert(node.id).inserted else { return "path node ids must be unique and not empty" }
                guard node.at.isInRange else { return "path node \(node.id) is out of range" }
            }
            for edge in paths.edges where !nodeIDs.contains(edge.from) || !nodeIDs.contains(edge.to) {
                return "a path edge refers to a node that does not exist"
            }
        }
        for area in parking ?? [] {
            guard area.polygon.count >= 3, area.polygon.allSatisfy(\.isInRange) else { return "parking \(area.id) needs 3 points in range" }
        }
        for road in roads ?? [] {
            guard road.line.count >= 2, road.line.allSatisfy(\.isInRange) else { return "road \(road.id) needs 2 points in range" }
        }
        return nil
    }
}
