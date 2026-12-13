// Copy of Tools/regie/Sources/RegieCore/Analytics/AnalyticsDataset.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

// The numbers the organizer sees, as one value. Everything here is an AGGREGATE: counts per
// quarter of an hour, per grid cell, per place, per group size band, per campaign. There is no
// type for a person, a name or a track, so no source can hand one to a view (decision 42).
//
// The demo set is one implementation (`AnalyticsSource`); a real source returns this same type.
// The file format is written by backend/tools/generate-demo-data.js and described in
// Tools/regie/README.md.

/// A latitude and longitude, written in the files as `[lat, lon]`.
public struct LatLon: Codable, Sendable, Equatable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        latitude = try container.decode(Double.self)
        longitude = try container.decode(Double.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()
        try container.encode(latitude)
        try container.encode(longitude)
    }
}

public struct AnalyticsDataset: Codable, Sendable, Equatable {
    public let schema: Int
    public let id: String
    public let title: String
    public let seed: Int
    public let venue: VenueOutline
    public let grid: HeatGrid
    public let places: [VenuePlace]
    public let days: [DayData]
    public let festival: FestivalTotals

    public static let supportedSchema = 1

    public func place(_ id: String) -> VenuePlace? { places.first { $0.id == id } }
    public func placeIndex(_ id: String) -> Int? { places.firstIndex { $0.id == id } }
}

public struct VenueOutline: Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let center: LatLon
    public let outline: [LatLon]
    public let zones: [VenueZone]
}

public struct VenueZone: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let capacity: Int
    public let polygon: [LatLon]
}

/// The grid of the heat map. The demo's cells are finer than the phones' 50 m (see
/// DECISIONS 92); the Regie draws whatever `cellMeters` says.
public struct HeatGrid: Codable, Sendable, Equatable {
    public let cellMeters: Double
    public let rows: Int
    public let columns: Int
    public let origin: LatLon
    public let cells: [HeatCell]
}

public struct HeatCell: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let row: Int
    public let column: Int
    public let center: LatLon
}

public enum PlaceKind: String, Codable, Sendable, CaseIterable {
    case stage, food, bar, toilets, medical, entrance
}

public struct VenuePlace: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let kind: PlaceKind
    public let coordinate: LatLon
}

public struct PlaceStats: Codable, Sendable, Equatable {
    public let placeId: String
    /// Persons arriving at the place, a person counted once per stop.
    public let visits: Int
    public let dwellMeanMinutes: Double
}

public struct Flow: Codable, Sendable, Equatable, Identifiable {
    public let from: String
    public let to: String
    /// Persons who went from `from` straight to `to`.
    public let count: Int
    public var id: String { from + ">" + to }
}

/// One band of group sizes. `persons` counts people, never groups, so the bands sum to the
/// attendance.
public struct GroupBand: Codable, Sendable, Equatable, Identifiable {
    public let label: String
    public let persons: Int
    public let groups: Int
    public var id: String { label }
}

public struct CampaignRecord: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let body: String
    public let placeId: String
    public let sentMinute: Int
    /// People inside when it was sent.
    public let audience: Int
    public let delivered: Int
    public let shown: Int
    public let opened: Int
    public let conversions: Int
}

public struct DayData: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let openMinute: Int
    public let closeMinute: Int
    public let bucketMinutes: Int
    /// Distinct people who came this day.
    public let attendance: Int
    public let groupCount: Int
    /// People inside at each bucket's instant.
    public let present: [Int]
    public let peakPresent: Int
    public let peakBucket: Int
    /// `occupancy[place][bucket]`.
    public let occupancy: [[Int]]
    /// `heat[bucket][cell]`.
    public let heat: [[Int]]
    public let placeStats: [PlaceStats]
    public let flows: [Flow]
    public let groups: [GroupBand]
    public let campaigns: [CampaignRecord]
}

public struct FestivalTotals: Codable, Sendable, Equatable {
    /// Distinct people over all the days.
    public let uniqueAttendance: Int
    public let dayCount: Int
    public let groups: [GroupBand]
}

// MARK: - Where the numbers come from

/// The seam for real data: the views read an `AnalyticsDataset` and know nothing about where
/// it came from. The demo files are one source; the backend's totals will be another.
public protocol AnalyticsSource: Sendable {
    /// Shown in the window ("Date demo: …").
    var name: String { get }
    /// True while the numbers are simulated. Every screen that shows them says "date demo".
    var isDemo: Bool { get }
    func load() throws -> AnalyticsDataset
}

public enum AnalyticsLoadError: Error, Equatable {
    case missingFile(String)
    case unreadable(String)
    case unsupportedSchema(Int)
    /// The numbers contradict each other: refused rather than shown.
    case incoherent([String])
}

/// The demo sets generated by backend/tools/generate-demo-data.js, bundled with the tool or
/// chosen with an open panel.
public struct DemoFileSource: AnalyticsSource {
    public enum Bundled: String, CaseIterable, Sendable {
        case haloOneDay = "demo-halo-1-zi"
        case nibiruThreeDays = "demo-nibiru-3-zile"

        public var title: String {
            switch self {
            case .haloOneDay: return "HALO, o zi"
            case .nibiruThreeDays: return "Nibiru, 3 zile"
            }
        }
    }

    public let url: URL?
    public let bundled: Bundled?

    public init(bundled: Bundled) {
        self.bundled = bundled
        self.url = Bundle.module.url(forResource: bundled.rawValue, withExtension: "json", subdirectory: "Resources")
    }

    public init(url: URL) {
        self.bundled = nil
        self.url = url
    }

    public var name: String { bundled?.title ?? url?.lastPathComponent ?? "fișier" }
    public var isDemo: Bool { true }

    public func load() throws -> AnalyticsDataset {
        guard let url else { throw AnalyticsLoadError.missingFile(name) }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw AnalyticsLoadError.unreadable(name) }
        let dataset: AnalyticsDataset
        do { dataset = try JSONDecoder().decode(AnalyticsDataset.self, from: data) } catch { throw AnalyticsLoadError.unreadable(name) }
        guard dataset.schema == AnalyticsDataset.supportedSchema else { throw AnalyticsLoadError.unsupportedSchema(dataset.schema) }
        let problems = Coherence.problems(in: dataset)
        guard problems.isEmpty else { throw AnalyticsLoadError.incoherent(problems) }
        return dataset
    }
}
