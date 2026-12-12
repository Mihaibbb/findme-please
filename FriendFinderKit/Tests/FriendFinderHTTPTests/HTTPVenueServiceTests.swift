import Foundation
import Testing
import FriendFinderKit
@testable import FriendFinderHTTP

private func json(_ text: String) -> Data { Data(text.utf8) }

private func jsonObject(_ data: Data) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary
}

@Suite struct HTTPVenueServiceTests {
    private let token = String(repeating: "0f", count: 32)
    private let placeID = "0123456789abcdef"

    private func make(
        apiKey: String? = "k3y",
        _ answer: @escaping @Sendable (URLRequest, Data) -> StubURLProtocol.Answer
    ) -> (service: HTTPVenueService, host: String) {
        let server = StubURLProtocol.server(answer)
        let service = HTTPVenueService(configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: apiKey), session: server.session)
        return (service, server.host)
    }

    private func only(_ host: String) throws -> StubURLProtocol.Recorded {
        let recorded = StubURLProtocol.requests(for: host)
        #expect(recorded.count == 1)
        return try #require(recorded.first)
    }

    /// A signed part of `size` bytes (the content does not matter to the client).
    private func part(_ size: Int, fill: UInt8 = 1) -> Data { Data(repeating: fill, count: size) }

    // MARK: Places

    @Test func placesGetsAndDecodes() async throws {
        let body = json("""
        {"now":1797076800000,"total":42,"places":[
          {"id":"00000000000000a1","name":"Food court","category":"restaurant","lat":44.5,"lon":-26.25,"radiusM":60,"cells":["1:2","-3:-4"],"count":7},
          {"id":"00000000000000a2","name":"Odd","category":"spaceport","lat":1,"lon":2,"radiusM":10,"cells":["bad","5:6"],"count":-1},
          {"id":"00000000000000a3","name":"Broken","lat":"x"}
        ]}
        """)
        let (service, host) = make { _, _ in .init(status: 200, body: body) }
        let answer = try await service.places()
        #expect(answer.total == 42)
        #expect(answer.places == [
            RawPlace(id: "00000000000000a1", name: "Food court", category: "restaurant",
                     coordinate: Coordinate(latitude: 44.5, longitude: -26.25), radiusMeters: 60,
                     cells: [CrowdCell(row: 1, col: 2), CrowdCell(row: -3, col: -4)], count: 7),
            RawPlace(id: "00000000000000a2", name: "Odd", category: "spaceport",
                     coordinate: Coordinate(latitude: 1, longitude: 2), radiusMeters: 10,
                     cells: [CrowdCell(row: 5, col: 6)], count: 0)
        ])
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "GET")
        #expect(recorded.request.url?.path == "/base/v1/places")
        #expect(recorded.request.url?.query == nil)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k3y")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == nil)
        #expect(recorded.body.isEmpty)
    }

    @Test(arguments: [
        #"{"now":1,"places":[]}"#,
        #"{"now":1,"total":-1,"places":[]}"#,
        #"{"now":1,"total":3}"#,
        "not json"
    ])
    func malformedPlacesAnswerThrowsMalformed(body: String) async {
        let (service, _) = make { _, _ in .init(status: 200, body: json(body)) }
        await #expect(throws: BackendError.malformed) { _ = try await service.places() }
    }

    @Test func savePlacePutsTheJSONBodyWithTheOrganizerToken() async throws {
        let (service, host) = make { _, _ in .init(status: 204) }
        let draft = PlaceDraft(name: "Main stage", category: .stage, coordinate: Coordinate(latitude: 44.25, longitude: 26.5), radiusMeters: 80)
        try await service.savePlace(id: placeID, draft: draft, cells: [CrowdCell(row: 1, col: -2), CrowdCell(row: 1, col: -1)], organizerToken: token)
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "PUT")
        #expect(recorded.request.url?.path == "/base/v1/places/0123456789abcdef")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == token)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k3y")
        #expect(recorded.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let expected: NSDictionary = [
            "name": "Main stage", "category": "stage", "lat": 44.25, "lon": 26.5, "radiusM": 80, "cells": ["1:-2", "1:-1"]
        ]
        #expect(jsonObject(recorded.body) == expected)
    }

    @Test func savePlaceRefusesBadInputWithoutARequest() async {
        let (service, host) = make { _, _ in .init(status: 204) }
        let draft = PlaceDraft(name: "A", category: .bar, coordinate: Coordinate(latitude: 0, longitude: 0), radiusMeters: 20)
        let cells = [CrowdCell(row: 0, col: 0)]
        await #expect(throws: BackendError.malformed) { try await service.savePlace(id: "0123456789ABCDEF", draft: draft, cells: cells, organizerToken: token) }
        await #expect(throws: BackendError.malformed) { try await service.savePlace(id: placeID, draft: draft, cells: [], organizerToken: token) }
        let tooMany = (0..<401).map { CrowdCell(row: 0, col: $0) }
        await #expect(throws: BackendError.malformed) { try await service.savePlace(id: placeID, draft: draft, cells: tooMany, organizerToken: token) }
        await #expect(throws: BackendError.malformed) { try await service.savePlace(id: placeID, draft: draft, cells: cells, organizerToken: "short") }
        await #expect(throws: BackendError.malformed) { try await service.deletePlace(id: placeID, organizerToken: token.uppercased()) }
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    @Test func deletePlaceSendsDeleteWithTheToken() async throws {
        let (service, host) = make(apiKey: nil) { _, _ in .init(status: 204) }
        try await service.deletePlace(id: placeID, organizerToken: token)
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "DELETE")
        #expect(recorded.request.url?.path == "/base/v1/places/0123456789abcdef")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == token)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == nil)
        #expect(recorded.body.isEmpty)
    }

    // MARK: Announcements

    @Test func announcementsGetsAndDecodesBase64Parts() async throws {
        let first = part(82, fill: 1)
        let second = part(158, fill: 2)
        let third = part(100, fill: 3)
        let body = json("""
        {"now":5,"announcements":[
          {"id":"00000000000000a1","parts":["\(first.base64EncodedString())","\(second.base64EncodedString())"]},
          {"id":"00000000000000a2","parts":["***"]},
          {"id":"00000000000000a3","parts":["\(third.base64EncodedString())"]}
        ]}
        """)
        let (service, host) = make { _, _ in .init(status: 200, body: body) }
        #expect(try await service.announcements() == [[first, second], [third]])
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "GET")
        #expect(recorded.request.url?.path == "/base/v1/announcements")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == nil)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k3y")
    }

    @Test func emptyAndMalformedAnnouncementAnswers() async throws {
        let (empty, _) = make { _, _ in .init(status: 200, body: json(#"{"now":5,"announcements":[]}"#)) }
        #expect(try await empty.announcements().isEmpty)
        let (broken, _) = make { _, _ in .init(status: 200, body: json(#"{"now":5}"#)) }
        await #expect(throws: BackendError.malformed) { _ = try await broken.announcements() }
    }

    @Test func publishPostsBase64PartsWithoutTheOrganizerHeader() async throws {
        let parts = [part(90, fill: 4), part(158, fill: 5)]
        let (service, host) = make { _, _ in .init(status: 204) }
        try await service.publishAnnouncement(parts: parts)
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "POST")
        #expect(recorded.request.url?.path == "/base/v1/announcements")
        #expect(recorded.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == nil)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k3y")
        let expected: NSDictionary = ["parts": parts.map { $0.base64EncodedString() }]
        #expect(jsonObject(recorded.body) == expected)
    }

    @Test func publishRefusesBadPartsWithoutARequest() async {
        let (service, host) = make { _, _ in .init(status: 204) }
        for parts in [[], [part(81)], [part(159)], Array(repeating: part(100), count: 5)] {
            await #expect(throws: BackendError.malformed) { try await service.publishAnnouncement(parts: parts) }
        }
        #expect(StubURLProtocol.requests(for: host).isEmpty)
    }

    // MARK: Statistics

    @Test func statsGetsWithTheTokenAndDecodes() async throws {
        let body = json("""
        {"now":1797076800500,"activeTokens":120,"occupiedCells":14,"activeGroups":9,"storedPackets":300,
         "places":4,"announcements":1,"history":[{"t":1797076740000,"activeTokens":110},{"t":1797076800000,"activeTokens":120}]}
        """)
        let (service, host) = make { _, _ in .init(status: 200, body: body) }
        let stats = try await service.stats(organizerToken: token)
        #expect(stats == VenueStats(
            activeTokens: 120, occupiedCells: 14, activeGroups: 9, storedPackets: 300, places: 4, announcements: 1,
            history: [
                VenueStats.Sample(time: Date(timeIntervalSince1970: 1_797_076_740), activeTokens: 110),
                VenueStats.Sample(time: Date(timeIntervalSince1970: 1_797_076_800), activeTokens: 120)
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_797_076_800.5)
        ))
        let recorded = try only(host)
        #expect(recorded.request.httpMethod == "GET")
        #expect(recorded.request.url?.path == "/base/v1/stats")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Organizer") == token)
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k3y")
    }

    @Test func malformedStatsThrowMalformed() async {
        let (service, _) = make { _, _ in .init(status: 200, body: json(#"{"now":1,"activeTokens":-1,"occupiedCells":0,"activeGroups":0,"storedPackets":0,"places":0,"announcements":0,"history":[]}"#)) }
        await #expect(throws: BackendError.malformed) { _ = try await service.stats(organizerToken: token) }
    }

    // MARK: Errors

    @Test func forbiddenIsHTTP403AndMeansNotOrganizer() async {
        let (service, _) = make { _, _ in .init(status: 403, body: json(#"{"error":"forbidden"}"#)) }
        let draft = PlaceDraft(name: "A", category: .bar, coordinate: Coordinate(latitude: 0, longitude: 0), radiusMeters: 20)
        await #expect(throws: BackendError.http(status: 403)) {
            try await service.savePlace(id: placeID, draft: draft, cells: [CrowdCell(row: 0, col: 0)], organizerToken: token)
        }
        await #expect(throws: BackendError.http(status: 403)) { try await service.deletePlace(id: placeID, organizerToken: token) }
        await #expect(throws: BackendError.http(status: 403)) { _ = try await service.stats(organizerToken: token) }
        await #expect(throws: BackendError.http(status: 403)) { try await service.publishAnnouncement(parts: [part(100)]) }
        #expect(BackendError.http(status: 403).venueError == .notOrganizer)
    }

    @Test func disabledIsHTTP503AndMeansUnavailable() async {
        let (service, _) = make { _, _ in .init(status: 503, body: json(#"{"error":"disabled"}"#)) }
        await #expect(throws: BackendError.http(status: 503)) { _ = try await service.announcements() }
        await #expect(throws: BackendError.http(status: 503)) { _ = try await service.places() }
        await #expect(throws: BackendError.http(status: 503)) { _ = try await service.stats(organizerToken: token) }
        #expect(BackendError.http(status: 503).venueError == .unavailable)
    }

    @Test func otherErrorsMap() async {
        let (limited, _) = make { _, _ in .init(status: 429, headers: ["Retry-After": "7"]) }
        await #expect(throws: BackendError.rateLimited(retryAfter: 7)) { _ = try await limited.stats(organizerToken: token) }
        let (offline, _) = make { _, _ in .init(status: 0, failure: .notConnectedToInternet) }
        await #expect(throws: BackendError.transport) { try await offline.deletePlace(id: placeID, organizerToken: token) }
        await #expect(throws: BackendError.transport) { _ = try await offline.places() }
        let (bad, _) = make { _, _ in .init(status: 400, body: json(#"{"error":"malformed"}"#)) }
        await #expect(throws: BackendError.http(status: 400)) { try await bad.publishAnnouncement(parts: [part(100)]) }
        #expect(BackendError.http(status: 400).venueError == .invalidPlace)
        #expect(BackendError.http(status: 401).venueError == .unavailable)
        #expect(BackendError.rateLimited(retryAfter: 1).venueError == .unavailable)
        #expect(BackendError.malformed.venueError == .unavailable)
        #expect(BackendError.transport.venueError == .unavailable)
    }
}
