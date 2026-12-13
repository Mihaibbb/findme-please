import Foundation

/// The optional `"scene"` key of a venue file: what surrounds the building in the 3D view (roads,
/// car parks, a forecourt) and how to place a supplied 3D model. A file with no `"scene"` key gets
/// bare ground around the building.
///
/// Everything in it is drawn, never measured: roads and car parks carry `estimated` when they are a
/// plausible guess rather than a survey. A broken entry is dropped on its own, so a typo never costs
/// the whole 3D view.
///
/// ```json
/// "scene": {
///   "roads":   [{ "id": "…", "name": "…", "widthMeters": 8, "path": [[lat, lon], …], "estimated": true }],
///   "parking": [{ "id": "…", "name": "…", "polygon": [[lat, lon], …4 corners…], "estimated": true }],
///   "plazas":  [{ "id": "…", "polygon": [[lat, lon], …], "estimated": true }],
///   "model":   { "scale": 1, "rotationDegrees": 0, "eastMeters": 0, "northMeters": 0, "upMeters": 0 }
/// }
/// ```
///
/// Car parks and forecourts must be convex (they are filled as a fan); the first edge of a car park
/// is the direction its rows of bays run along.
struct VenueSceneSpec: Equatable, Sendable {
    var roads: [Road] = []
    var parking: [Parking] = []
    var plazas: [Plaza] = []
    var model: Model?

    static let empty = VenueSceneSpec()

    struct Road: Decodable, Equatable, Sendable {
        let id: String
        let name: String?
        let widthMeters: Double
        let path: [VenuePoint]
        let estimated: Bool?
    }

    struct Parking: Decodable, Equatable, Sendable {
        let id: String
        let name: String?
        let polygon: [VenuePoint]
        let estimated: Bool?
        /// The share of bays with a car in them, 0...1; 0.55 when the file does not say.
        let occupancy: Double?
    }

    struct Plaza: Decodable, Equatable, Sendable {
        let id: String
        let polygon: [VenuePoint]
        let estimated: Bool?
    }

    /// How a supplied `.usdz` (in `Venue/Resources/Model`) is put on the plan. The model is read as
    /// metres, y up, with its origin at the venue's centre (`center` in the file) and its north
    /// along -z. These numbers correct what the export did not get right.
    struct Model: Decodable, Equatable, Sendable {
        let scale: Double?
        let rotationDegrees: Double?
        let eastMeters: Double?
        let northMeters: Double?
        let upMeters: Double?
    }
}

extension VenueSceneSpec: Decodable {
    private enum CodingKeys: String, CodingKey { case roads, parking, plazas, model }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        roads = (try container.decodeLossy(Road.self, forKey: .roads)).filter { road in
            road.path.count >= 2 && road.path.allSatisfy(\.isInRange) && road.widthMeters.isFinite && road.widthMeters > 0
        }
        parking = (try container.decodeLossy(Parking.self, forKey: .parking)).filter { lot in
            lot.polygon.count >= 3 && lot.polygon.allSatisfy(\.isInRange)
        }
        plazas = (try container.decodeLossy(Plaza.self, forKey: .plazas)).filter { plaza in
            plaza.polygon.count >= 3 && plaza.polygon.allSatisfy(\.isInRange)
        }
        model = try? container.decodeIfPresent(Model.self, forKey: .model)
    }
}

private extension KeyedDecodingContainer {
    /// An array whose broken elements are skipped; an absent key is an empty array.
    func decodeLossy<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> [T] {
        guard contains(key) else { return [] }
        var list = try nestedUnkeyedContainer(forKey: key)
        var result: [T] = []
        while !list.isAtEnd {
            if let element = try? list.decode(T.self) {
                result.append(element)
            } else {
                _ = try? list.decode(Skip.self)
            }
        }
        return result
    }

    /// Reads, and ignores, any value: the way past an element that failed to decode.
    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }
}

extension VenueSceneSpec {
    /// The `scene` of the venue file whose id is `planID`: found among the app's JSON files, read once.
    /// A file that is missing, unreadable or has no `"scene"` gives `.empty`.
    static func load(planID: String, in bundle: Bundle = .main) -> VenueSceneSpec {
        let urls = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Resources") ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Venue/Resources") ?? [])
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: url), let spec = decode(data, planID: planID) else { continue }
            return spec
        }
        return .empty
    }

    /// The `scene` of one file's bytes when its id is `planID`; `nil` when it is another file.
    static func decode(_ data: Data, planID: String) -> VenueSceneSpec? {
        struct Envelope: Decodable {
            let id: String
            let scene: VenueSceneSpec?
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.id == planID else { return nil }
        return envelope.scene ?? .empty
    }

    /// The `.usdz` the owner may have put in `Venue/Resources/Model`, if any.
    static func suppliedModelURL(in bundle: Bundle = .main) -> URL? {
        let urls = (bundle.urls(forResourcesWithExtension: "usdz", subdirectory: nil) ?? [])
            + (bundle.urls(forResourcesWithExtension: "usdz", subdirectory: "Model") ?? [])
            + (bundle.urls(forResourcesWithExtension: "usdz", subdirectory: "Resources/Model") ?? [])
            + (bundle.urls(forResourcesWithExtension: "usdz", subdirectory: "Venue/Resources/Model") ?? [])
        return urls.min { $0.lastPathComponent < $1.lastPathComponent }
    }
}
