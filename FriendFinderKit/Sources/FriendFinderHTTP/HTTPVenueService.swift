import Foundation
import FriendFinderKit

/// A `VenueService` over our own backend (API version 1): `GET /v1/places`,
/// `PUT|DELETE /v1/places/{id}`, `GET|POST /v1/announcements` and `GET /v1/stats`.
///
/// Organizer routes carry the organizer token in `X-FF-Organizer`; no other route does.
/// No retries: the caller retries on its own schedule. Errors are `BackendError`; a refused
/// organizer token is `BackendError.http(status: 403)` (the enum cannot gain a case outside
/// its file), which `venueError` reads as `VenueError.notOrganizer`. Never logs anything.
public final class HTTPVenueService: VenueService {
    static let organizerHeader = "X-FF-Organizer"
    /// Parts of one announcement the server accepts.
    public static let announcementPartCountRange = 1...4
    /// Sizes of one signed announcement part, in bytes.
    public static let announcementPartSizeRange = 82...158
    /// Cells one place may cover.
    public static let placeCellCountRange = 1...CrowdCell.maximumCoverCount

    private let client: BackendClient
    private let session: URLSession
    private let ownsSession: Bool

    /// - Parameter session: injected for tests; by default an ephemeral session without
    ///   cookies or cache, owned by this service.
    public init(configuration: BackendConfiguration, session: URLSession? = nil) {
        // `BackendClient.send` has no way to add a header, so organizer requests are sent
        // here on the same session, built with the client's `makeRequest`.
        if let session {
            self.session = session
            self.ownsSession = false
        } else {
            self.session = URLSession(configuration: BackendClient.sessionConfiguration(timeout: configuration.timeout))
            self.ownsSession = true
        }
        self.client = BackendClient(configuration: configuration, session: self.session)
    }

    deinit {
        if ownsSession { session.finishTasksAndInvalidate() }
    }

    // MARK: Places

    public func places() async throws -> (total: Int, places: [RawPlace]) {
        let data = try await client.send(method: "GET", path: ["v1", "places"])
        guard let response = try? JSONDecoder().decode(PlacesResponse.self, from: data), response.total >= 0 else {
            throw BackendError.malformed
        }
        // An entry that does not decode is left out rather than failing every place.
        let places = response.places.compactMap { entry -> RawPlace? in
            guard let place = entry.value else { return nil }
            return RawPlace(
                id: place.id,
                name: place.name,
                category: place.category,
                coordinate: Coordinate(latitude: place.lat, longitude: place.lon),
                radiusMeters: place.radiusM,
                cells: place.cells.compactMap(CrowdCell.init(id:)),
                count: max(0, place.count)
            )
        }
        return (response.total, places)
    }

    /// Throws `BackendError.malformed`, before sending, for an id that is not 16 lowercase hex,
    /// a token that is not 64 lowercase hex, or a cell count outside 1...400.
    public func savePlace(id: String, draft: PlaceDraft, cells: [CrowdCell], organizerToken: String) async throws {
        guard Self.isLowercaseHex(id, length: 16),
              Self.placeCellCountRange.contains(cells.count) else { throw BackendError.malformed }
        let body = PlaceBody(
            name: draft.name,
            category: draft.category.rawValue,
            lat: draft.coordinate.latitude,
            lon: draft.coordinate.longitude,
            radiusM: draft.radiusMeters,
            cells: cells.map(\.id)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let encoded = try? encoder.encode(body) else { throw BackendError.malformed }
        _ = try await sendOrganizer(
            method: "PUT",
            path: ["v1", "places", id],
            token: organizerToken,
            body: encoded
        )
    }

    public func deletePlace(id: String, organizerToken: String) async throws {
        guard Self.isLowercaseHex(id, length: 16) else { throw BackendError.malformed }
        _ = try await sendOrganizer(method: "DELETE", path: ["v1", "places", id], token: organizerToken)
    }

    // MARK: Announcements

    /// Announcements whose id or a part does not decode are left out.
    public func announcements() async throws -> [[Data]] {
        let data = try await client.send(method: "GET", path: ["v1", "announcements"])
        guard let response = try? JSONDecoder().decode(AnnouncementsResponse.self, from: data) else {
            throw BackendError.malformed
        }
        return response.announcements.compactMap { announcement -> [Data]? in
            let parts = announcement.parts.compactMap { Data(base64Encoded: $0) }
            guard !parts.isEmpty, parts.count == announcement.parts.count else { return nil }
            return parts
        }
    }

    /// Throws `BackendError.malformed`, before sending, unless there are 1...4 parts of
    /// 82...158 bytes each.
    public func publishAnnouncement(parts: [Data]) async throws {
        guard Self.announcementPartCountRange.contains(parts.count),
              parts.allSatisfy({ Self.announcementPartSizeRange.contains($0.count) }) else {
            throw BackendError.malformed
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let body = try? encoder.encode(AnnouncementBody(parts: parts.map { $0.base64EncodedString() })) else {
            throw BackendError.malformed
        }
        _ = try await client.send(
            method: "POST",
            path: ["v1", "announcements"],
            body: body,
            contentType: "application/json"
        )
    }

    // MARK: Statistics

    public func stats(organizerToken: String) async throws -> VenueStats {
        let data = try await sendOrganizer(method: "GET", path: ["v1", "stats"], token: organizerToken)
        guard let response = try? JSONDecoder().decode(StatsResponse.self, from: data),
              [response.activeTokens, response.occupiedCells, response.activeGroups,
               response.storedPackets, response.places, response.announcements].allSatisfy({ $0 >= 0 }) else {
            throw BackendError.malformed
        }
        return VenueStats(
            activeTokens: response.activeTokens,
            occupiedCells: response.occupiedCells,
            activeGroups: response.activeGroups,
            storedPackets: response.storedPackets,
            places: response.places,
            announcements: response.announcements,
            history: response.history.map {
                VenueStats.Sample(time: Date(unixMilliseconds: $0.t), activeTokens: max(0, $0.activeTokens))
            },
            fetchedAt: Date(unixMilliseconds: response.now)
        )
    }

    // MARK: Plumbing

    /// As `BackendClient.send`, plus `X-FF-Organizer`. Throws `BackendError.malformed`,
    /// before sending, for a token that is not 64 lowercase hex.
    private func sendOrganizer(method: String, path: [String], token: String, body: Data? = nil) async throws -> Data {
        guard Self.isLowercaseHex(token, length: 64) else { throw BackendError.malformed }
        var request = try client.makeRequest(
            method: method,
            path: path,
            query: [],
            body: body,
            contentType: body == nil ? nil : "application/json"
        )
        request.setValue(token, forHTTPHeaderField: Self.organizerHeader)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BackendError.transport
        }
        guard let http = response as? HTTPURLResponse else { throw BackendError.transport }
        switch http.statusCode {
        case 200..<300:
            return data
        case 429:
            let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
                .flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }
                .flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            throw BackendError.rateLimited(retryAfter: retryAfter)
        default:
            throw BackendError.http(status: http.statusCode)
        }
    }

    static func isLowercaseHex(_ text: String, length: Int) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy { byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
        }
    }

    // MARK: Wire types

    /// Decodes to `nil` instead of failing, so one bad entry does not spoil a list.
    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) throws {
            value = try? Value(from: decoder)
        }
    }

    private struct PlacesResponse: Decodable {
        struct Entry: Decodable {
            let id: String
            let name: String
            let category: String
            let lat: Double
            let lon: Double
            let radiusM: Int
            let cells: [String]
            let count: Int
        }

        let now: Int64
        let total: Int
        let places: [Lossy<Entry>]
    }

    private struct PlaceBody: Encodable {
        let name: String
        let category: String
        let lat: Double
        let lon: Double
        let radiusM: Int
        let cells: [String]
    }

    private struct AnnouncementsResponse: Decodable {
        struct Entry: Decodable {
            let id: String
            let parts: [String]
        }

        let now: Int64
        let announcements: [Entry]
    }

    private struct AnnouncementBody: Encodable {
        let parts: [String]
    }

    private struct StatsResponse: Decodable {
        struct Sample: Decodable {
            let t: Int64
            let activeTokens: Int
        }

        let now: Int64
        let activeTokens: Int
        let occupiedCells: Int
        let activeGroups: Int
        let storedPackets: Int
        let places: Int
        let announcements: Int
        let history: [Sample]
    }
}

extension BackendError: VenueErrorConvertible {
    /// 403 is a refused organizer token or announcement signature; 400 a place or
    /// announcement the server does not accept; anything else, including 503 (the venue
    /// features are disabled on the server), is `unavailable`.
    public var venueError: VenueError {
        switch self {
        case .http(status: 403): return .notOrganizer
        case .http(status: 400): return .invalidPlace
        case .http, .rateLimited, .malformed, .transport: return .unavailable
        }
    }
}
