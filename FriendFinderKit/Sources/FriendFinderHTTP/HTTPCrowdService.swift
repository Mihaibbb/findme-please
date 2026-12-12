import Foundation
import FriendFinderKit

/// A `CrowdService` over our own backend (API version 1):
/// `POST /v1/crowd/reports` and `GET /v1/crowd/cells?row=&col=&radius=`.
///
/// No retries: the caller already retries on its own schedule. Errors are `BackendError`.
public final class HTTPCrowdService: CrowdService {
    /// Reports per request the server accepts; more are sent in several requests.
    public static let maxReportsPerRequest = 50
    /// Radii the server accepts; others are clamped into this range.
    public static let radiusRange = 1...40

    private let client: BackendClient

    /// - Parameter session: injected for tests; by default an ephemeral session without
    ///   cookies or cache, owned by this service.
    public init(configuration: BackendConfiguration, session: URLSession? = nil) {
        self.client = BackendClient(configuration: configuration, session: session)
    }

    /// Sends the reports, at most 50 per request, in order. Does nothing for an empty list.
    /// Throws `BackendError.malformed`, before sending anything, if a token is not
    /// 32 lowercase hex characters.
    public func report(_ reports: [CrowdReport]) async throws {
        guard reports.allSatisfy({ Self.isValidToken($0.token) }) else { throw BackendError.malformed }
        var start = reports.startIndex
        while start < reports.endIndex {
            let end = min(start + Self.maxReportsPerRequest, reports.endIndex)
            let body = ReportsBody(v: 1, reports: reports[start..<end].map { ReportsBody.Report(cell: $0.cell.id, token: $0.token) })
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            _ = try await client.send(
                method: "POST",
                path: ["v1", "crowd", "reports"],
                body: try encoder.encode(body),
                contentType: "application/json"
            )
            start = end
        }
    }

    public func counts(around cell: CrowdCell, radius: Int) async throws -> CrowdCounts {
        let clamped = min(Self.radiusRange.upperBound, max(Self.radiusRange.lowerBound, radius))
        let data = try await client.send(
            method: "GET",
            path: ["v1", "crowd", "cells"],
            query: [
                URLQueryItem(name: "row", value: String(cell.row)),
                URLQueryItem(name: "col", value: String(cell.col)),
                URLQueryItem(name: "radius", value: String(clamped))
            ]
        )
        guard let response = try? JSONDecoder().decode(CellsResponse.self, from: data),
              response.total >= 0 else {
            throw BackendError.malformed
        }
        let cells = try response.cells.map { entry -> CrowdCounts.CellCount in
            guard let cell = CrowdCell(id: entry.cell), entry.count >= 0 else { throw BackendError.malformed }
            return CrowdCounts.CellCount(cell: cell, count: entry.count)
        }
        return CrowdCounts(total: response.total, cells: cells, serverTime: Date(unixMilliseconds: response.now))
    }

    static func isValidToken(_ token: String) -> Bool {
        token.utf8.count == 32 && token.utf8.allSatisfy { byte in
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
        }
    }

    private struct ReportsBody: Encodable {
        struct Report: Encodable {
            let cell: String
            let token: String
        }

        let v: Int
        let reports: [Report]
    }

    private struct CellsResponse: Decodable {
        struct Entry: Decodable {
            let cell: String
            let count: Int
        }

        let now: Int64
        let windowSeconds: Int?
        let total: Int
        let cells: [Entry]
    }
}
