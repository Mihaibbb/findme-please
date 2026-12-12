import Foundation

// Places and venue statistics.
//
// A place is a named point of the venue (a restaurant, a stage, the medical point) that the
// organizer defines. Its crowd count is the number of anonymous crowd tokens whose latest
// cell is one of the place's cells: the server counts, nobody's identity is involved.

// MARK: - Places

/// What a place is, as the organizer chose it. Unknown categories from the server are `other`.
public enum PlaceCategory: String, Sendable, CaseIterable {
    case restaurant
    case bar
    case stage
    case entrance
    case toilets
    case medical
    case other
}

/// A named place of the venue with its current crowd count, ready to show.
public struct Place: Sendable, Equatable, Identifiable {
    /// 16 lowercase hex characters, chosen by the organizer's phone when the place was made.
    public let id: String
    public let name: String
    public let category: PlaceCategory
    public let coordinate: Coordinate
    /// Radius of the place's area, in meters.
    public let radiusMeters: Int
    /// Anonymous phones counted in the place's cells; 0 when below the server's minimum.
    public let count: Int
    /// `count` divided by the venue total, in 0...1; 0 when the total is 0.
    public let share: Double
    /// Decided by `CrowdLevel.level(count:share:)`, as for crowd cells.
    public let level: CrowdLevel

    /// Derives `share` and `level` from `count` and the venue `total`. A negative count counts as 0.
    public init(
        id: String,
        name: String,
        category: PlaceCategory,
        coordinate: Coordinate,
        radiusMeters: Int,
        count: Int,
        total: Int
    ) {
        let count = max(0, count)
        let share = total > 0 ? min(1, max(0, Double(count) / Double(total))) : 0
        self.id = id
        self.name = name
        self.category = category
        self.coordinate = coordinate
        self.radiusMeters = radiusMeters
        self.count = count
        self.share = share
        self.level = CrowdLevel.level(count: count, share: share)
    }
}

/// Every place of the venue with its crowd.
public struct PlacesSnapshot: Sendable, Equatable {
    /// Busiest first: by count descending, then by name (case-insensitive), then by id.
    public let places: [Place]
    /// Distinct anonymous phones active anywhere in the venue.
    public let total: Int
    /// When the places were fetched (phone time); `nil` for `empty`.
    public let updatedAt: Date?

    public static let empty = PlacesSnapshot(places: [], total: 0, updatedAt: nil)

    /// Orders `places` busiest first. A negative total counts as 0.
    public init(places: [Place], total: Int, updatedAt: Date?) {
        self.places = places.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            let left = lhs.name.lowercased()
            let right = rhs.name.lowercased()
            if left != right { return left < right }
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        self.total = max(0, total)
        self.updatedAt = updatedAt
    }
}

/// What the organizer types when creating or editing a place.
public struct PlaceDraft: Sendable, Equatable {
    /// Allowed length of the trimmed name, in characters (and in UTF-16 code units, as the
    /// server counts them).
    public static let nameLengthRange = 1...60
    /// Allowed radius, in meters.
    public static let radiusRange = 10...500

    public var name: String
    public var category: PlaceCategory
    public var coordinate: Coordinate
    public var radiusMeters: Int

    public init(name: String, category: PlaceCategory, coordinate: Coordinate, radiusMeters: Int) {
        self.name = name
        self.category = category
        self.coordinate = coordinate
        self.radiusMeters = radiusMeters
    }

    /// The draft with its name trimmed of surrounding whitespace, if it can be saved.
    ///
    /// Throws `VenueError.invalidPlace` unless the trimmed name is 1...60 characters (and at
    /// most 60 UTF-16 code units), the radius is 10...500 m and the coordinate is a finite
    /// latitude in -90...90 and longitude in -180...180.
    @discardableResult
    public func validated() throws -> PlaceDraft {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.nameLengthRange.contains(trimmed.count),
              trimmed.utf16.count <= Self.nameLengthRange.upperBound,
              Self.radiusRange.contains(radiusMeters),
              coordinate.isValidPlaceCoordinate else {
            throw VenueError.invalidPlace
        }
        var copy = self
        copy.name = trimmed
        return copy
    }
}

// MARK: - Organizer statistics

/// Anonymous totals for the whole venue, for the organizer's dashboard. No identity or
/// individual position is part of it.
public struct VenueStats: Sendable, Equatable {
    /// One per-minute sample of the active token count.
    public struct Sample: Sendable, Equatable {
        public let time: Date
        public let activeTokens: Int

        public init(time: Date, activeTokens: Int) {
            self.time = time
            self.activeTokens = activeTokens
        }
    }

    /// Distinct anonymous crowd tokens with a report in the last 180 s.
    public let activeTokens: Int
    /// Cells holding at least one active token.
    public let occupiedCells: Int
    /// Groups with a packet in the last 600 s.
    public let activeGroups: Int
    /// Encrypted packets the server holds.
    public let storedPackets: Int
    /// Places defined.
    public let places: Int
    /// Announcements valid now.
    public let announcements: Int
    /// One sample per minute for the last 60 minutes, oldest first.
    public let history: [Sample]
    /// When the statistics were fetched (phone time).
    public let fetchedAt: Date

    public init(
        activeTokens: Int,
        occupiedCells: Int,
        activeGroups: Int,
        storedPackets: Int,
        places: Int,
        announcements: Int,
        history: [Sample],
        fetchedAt: Date
    ) {
        self.activeTokens = activeTokens
        self.occupiedCells = occupiedCells
        self.activeGroups = activeGroups
        self.storedPackets = storedPackets
        self.places = places
        self.announcements = announcements
        self.history = history
        self.fetchedAt = fetchedAt
    }
}

// MARK: - Errors

/// Why a venue operation failed.
public enum VenueError: Error, Sendable, Equatable {
    /// The organizer code was refused (or an announcement's signature was).
    case notOrganizer
    /// The place (or announcement) does not fit the rules.
    case invalidPlace
    /// The backend could not be reached or did not answer usefully.
    case unavailable
}

/// An error a `VenueService` implementation throws that knows which `VenueError` it means.
/// Errors that do not conform are reported as `VenueError.unavailable`.
public protocol VenueErrorConvertible: Error {
    var venueError: VenueError { get }
}

// MARK: - Service

/// One place as the backend lists it, before any validation.
public struct RawPlace: Sendable, Equatable {
    public let id: String
    public let name: String
    /// The server's category word; unknown words become `PlaceCategory.other`.
    public let category: String
    public let coordinate: Coordinate
    public let radiusMeters: Int
    public let cells: [CrowdCell]
    public let count: Int

    public init(
        id: String,
        name: String,
        category: String,
        coordinate: Coordinate,
        radiusMeters: Int,
        cells: [CrowdCell],
        count: Int
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.coordinate = coordinate
        self.radiusMeters = radiusMeters
        self.cells = cells
        self.count = count
    }
}

/// The venue backend, supplied by the host app (for example `HTTPVenueService`): places,
/// announcements and organizer statistics. Implementations do not retry.
public protocol VenueService: Sendable {
    /// Every place with its count, and the number of anonymous phones active in the venue.
    func places() async throws -> (total: Int, places: [RawPlace])

    /// Creates or replaces the place `id` (16 lowercase hex). Organizer only.
    func savePlace(id: String, draft: PlaceDraft, cells: [CrowdCell], organizerToken: String) async throws

    /// Deletes the place `id`. Organizer only.
    func deletePlace(id: String, organizerToken: String) async throws

    /// Every announcement valid now, newest first; each inner array is the signed parts of
    /// one announcement, in index order, as raw bytes. Not verified here.
    func announcements() async throws -> [[Data]]

    /// Uploads the complete set of signed parts of one announcement.
    func publishAnnouncement(parts: [Data]) async throws

    /// Anonymous totals for the venue. Organizer only.
    func stats(organizerToken: String) async throws -> VenueStats
}

// MARK: - Helpers

extension Coordinate {
    /// Finite, latitude in -90...90 and longitude in -180...180.
    var isValidPlaceCoordinate: Bool {
        latitude.isFinite && longitude.isFinite
            && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

enum VenueIdentifier {
    /// 16 lowercase hex characters.
    static func isValid(_ id: String) -> Bool {
        id.utf8.count == 16 && id.utf8.allSatisfy { byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
        }
    }
}
