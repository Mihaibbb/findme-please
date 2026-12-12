import Foundation
import Testing
import FriendFinderKit
@testable import FriendFinderHTTP

private func json(_ text: String) -> Data { Data(text.utf8) }

private func jsonObject(_ data: Data) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: data)) as? NSDictionary
}

@Suite struct HTTPInternetTransportTests {
    private let tag = GroupTag(rawValue: 0x00ab_cdef_0123_4567)

    @Test func publishPostsTheRawBytesToTheTagPath() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let transport = HTTPInternetTransport(
            configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: "s3cret"),
            session: server.session
        )
        let packet = Data((0..<60).map { UInt8($0) })
        try await transport.publish(packet, group: tag)
        let recorded = try #require(StubURLProtocol.requests(for: server.host).first)
        #expect(recorded.request.httpMethod == "POST")
        #expect(recorded.request.url?.path == "/base/v1/groups/00abcdef01234567/packets")
        #expect(recorded.request.url?.query == nil)
        #expect(recorded.request.value(forHTTPHeaderField: "Content-Type") == "application/octet-stream")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "s3cret")
        #expect(recorded.request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(recorded.body == packet)
    }

    @Test func tagPathIsSixteenLowercaseHex() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let transport = HTTPInternetTransport(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        for raw: UInt64 in [0, 1, 0xFFFF_FFFF_FFFF_FFFF, 0xDEAD_BEEF_0000_00AA] {
            try await transport.publish(Data([1]), group: GroupTag(rawValue: raw))
        }
        let tags = StubURLProtocol.requests(for: server.host).compactMap { $0.request.url?.pathComponents.dropLast().last }
        #expect(tags == ["0000000000000000", "0000000000000001", "ffffffffffffffff", "deadbeef000000aa"])
        for tag in tags {
            #expect(tag.range(of: "^[0-9a-f]{16}$", options: .regularExpression) != nil)
        }
    }

    @Test func noKeyHeaderWithoutAKey() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        for key in [nil, ""] as [String?] {
            let transport = HTTPInternetTransport(configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: key), session: server.session)
            try await transport.publish(Data([1, 2]), group: tag)
        }
        #expect(StubURLProtocol.requests(for: server.host).allSatisfy { $0.request.value(forHTTPHeaderField: "X-FF-Key") == nil })
    }

    @Test func packetsOutsideTheAcceptedSizesAreRefusedWithoutARequest() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let transport = HTTPInternetTransport(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        await #expect(throws: BackendError.malformed) { try await transport.publish(Data(), group: tag) }
        await #expect(throws: BackendError.malformed) { try await transport.publish(Data(count: 257), group: tag) }
        try await transport.publish(Data(count: 256), group: tag)
        #expect(StubURLProtocol.requests(for: server.host).count == 1)
    }

    @Test func fetchAsksSinceInMillisecondsAndDecodesBase64() async throws {
        let first = Data([0x01, 0x02, 0xFF])
        let second = Data((0..<100).map { UInt8($0 * 7 % 256) })
        let body = json(#"{"now":1797076800123,"packets":["\#(first.base64EncodedString())","\#(second.base64EncodedString())"]}"#)
        let server = StubURLProtocol.server { _, _ in .init(status: 200, headers: ["Content-Type": "application/json"], body: body) }
        let transport = HTTPInternetTransport(
            configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: "k"),
            session: server.session
        )
        let since = Date(timeIntervalSince1970: 1_797_076_200.4567)
        let packets = try await transport.fetch(group: tag, since: since)
        #expect(packets == [first, second])
        let recorded = try #require(StubURLProtocol.requests(for: server.host).first)
        #expect(recorded.request.httpMethod == "GET")
        #expect(recorded.request.url?.path == "/base/v1/groups/00abcdef01234567/packets")
        #expect(recorded.request.url?.query == "since=1797076200456")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "k")
        #expect(recorded.body.isEmpty)
    }

    @Test func emptyPacketListDecodes() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 200, body: json(#"{"now":1,"packets":[]}"#)) }
        let transport = HTTPInternetTransport(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        #expect(try await transport.fetch(group: tag, since: Date()).isEmpty)
    }

    @Test(arguments: [
        #"{"now":1}"#,
        #"{"now":1,"packets":["@@not base64@@"]}"#,
        #"{"now":1,"packets":[3]}"#,
        "not json",
        ""
    ])
    func malformedFetchAnswersThrowMalformed(_ body: String) async {
        let server = StubURLProtocol.server { _, _ in .init(status: 200, body: json(body)) }
        let transport = HTTPInternetTransport(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        await #expect(throws: BackendError.malformed) { _ = try await transport.fetch(group: tag, since: Date()) }
    }
}

@Suite struct HTTPCrowdServiceTests {
    private let token = "0123456789abcdef0123456789abcdef"

    @Test func reportPostsTheJSONBody() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: "key"), session: server.session)
        try await service.report([
            CrowdReport(cell: CrowdCell(row: 99_843, col: -40_125), token: token),
            CrowdReport(cell: CrowdCell(row: -1, col: 0), token: token)
        ])
        let recorded = try #require(StubURLProtocol.requests(for: server.host).first)
        #expect(recorded.request.httpMethod == "POST")
        #expect(recorded.request.url?.path == "/base/v1/crowd/reports")
        #expect(recorded.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "key")
        let expected: NSDictionary = [
            "v": 1,
            "reports": [
                ["cell": "99843:-40125", "token": token],
                ["cell": "-1:0", "token": token]
            ]
        ]
        #expect(jsonObject(recorded.body) == expected)
    }

    @Test func moreThanFiftyReportsGoInSeveralRequests() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        let reports = (0..<120).map { CrowdReport(cell: CrowdCell(row: $0, col: 0), token: token) }
        try await service.report(reports)
        let sizes = StubURLProtocol.requests(for: server.host).map { (jsonObject($0.body)?["reports"] as? [Any])?.count }
        #expect(sizes == [50, 50, 20])
        try await service.report([])
        #expect(StubURLProtocol.requests(for: server.host).count == 3)
    }

    @Test(arguments: ["", "0123456789ABCDEF0123456789ABCDEF", "0123456789abcdef", "0123456789abcdef0123456789abcdeg"])
    func badTokensAreRefusedWithoutARequest(_ bad: String) async {
        let server = StubURLProtocol.server { _, _ in .init(status: 204) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        await #expect(throws: BackendError.malformed) {
            try await service.report([CrowdReport(cell: CrowdCell(row: 0, col: 0), token: bad)])
        }
        #expect(StubURLProtocol.requests(for: server.host).isEmpty)
    }

    @Test func countsAsksForTheSquareAndDecodes() async throws {
        let body = json(#"{"now":1797076800500,"windowSeconds":180,"total":17,"cells":[{"cell":"99843:-40125","count":9},{"cell":"-3:4","count":3}]}"#)
        let server = StubURLProtocol.server { _, _ in .init(status: 200, body: body) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL, apiKey: "key"), session: server.session)
        let counts = try await service.counts(around: CrowdCell(row: 99_840, col: -40_120), radius: 20)
        #expect(counts == CrowdCounts(
            total: 17,
            cells: [.init(cell: CrowdCell(row: 99_843, col: -40_125), count: 9), .init(cell: CrowdCell(row: -3, col: 4), count: 3)],
            serverTime: Date(timeIntervalSince1970: 1_797_076_800.5)
        ))
        let recorded = try #require(StubURLProtocol.requests(for: server.host).first)
        #expect(recorded.request.httpMethod == "GET")
        #expect(recorded.request.url?.path == "/base/v1/crowd/cells")
        #expect(recorded.request.url?.query == "row=99840&col=-40120&radius=20")
        #expect(recorded.request.value(forHTTPHeaderField: "X-FF-Key") == "key")
    }

    @Test func radiusIsClampedToTheServerRange() async throws {
        let server = StubURLProtocol.server { _, _ in .init(status: 200, body: json(#"{"now":0,"windowSeconds":180,"total":0,"cells":[]}"#)) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        _ = try await service.counts(around: CrowdCell(row: 0, col: 0), radius: 0)
        _ = try await service.counts(around: CrowdCell(row: 0, col: 0), radius: 99)
        let queries = StubURLProtocol.requests(for: server.host).map { $0.request.url?.query }
        #expect(queries == ["row=0&col=0&radius=1", "row=0&col=0&radius=40"])
    }

    @Test(arguments: [
        #"{"now":1,"windowSeconds":180,"total":3,"cells":[{"cell":"1;2","count":3}]}"#,
        #"{"now":1,"windowSeconds":180,"total":3,"cells":[{"cell":"1:2","count":-1}]}"#,
        #"{"now":1,"windowSeconds":180,"total":-3,"cells":[]}"#,
        #"{"now":1,"windowSeconds":180,"cells":[]}"#,
        "[]"
    ])
    func malformedCountsThrowMalformed(_ body: String) async {
        let server = StubURLProtocol.server { _, _ in .init(status: 200, body: json(body)) }
        let service = HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
        await #expect(throws: BackendError.malformed) { _ = try await service.counts(around: CrowdCell(row: 0, col: 0), radius: 5) }
    }
}

@Suite struct BackendErrorMappingTests {
    private func service(_ answer: StubURLProtocol.Answer) -> HTTPCrowdService {
        let server = StubURLProtocol.server { _, _ in answer }
        return HTTPCrowdService(configuration: BackendConfiguration(baseURL: server.baseURL), session: server.session)
    }

    @Test(arguments: [400, 401, 404, 413, 500, 503, 302])
    func nonSuccessStatusesThrowHTTP(_ status: Int) async {
        let service = service(.init(status: status, body: json(#"{"error":"nope"}"#)))
        await #expect(throws: BackendError.http(status: status)) { _ = try await service.counts(around: CrowdCell(row: 0, col: 0), radius: 1) }
        await #expect(throws: BackendError.http(status: status)) {
            try await service.report([CrowdReport(cell: CrowdCell(row: 0, col: 0), token: String(repeating: "a", count: 32))])
        }
    }

    @Test func tooManyRequestsCarriesRetryAfter() async {
        await #expect(throws: BackendError.rateLimited(retryAfter: 12)) {
            _ = try await service(.init(status: 429, headers: ["Retry-After": "12"])).counts(around: CrowdCell(row: 0, col: 0), radius: 1)
        }
        await #expect(throws: BackendError.rateLimited(retryAfter: nil)) {
            _ = try await service(.init(status: 429)).counts(around: CrowdCell(row: 0, col: 0), radius: 1)
        }
        await #expect(throws: BackendError.rateLimited(retryAfter: nil)) {
            _ = try await service(.init(status: 429, headers: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"])).counts(around: CrowdCell(row: 0, col: 0), radius: 1)
        }
    }

    @Test func transportFailuresThrowTransport() async {
        for code in [URLError.Code.notConnectedToInternet, .timedOut, .secureConnectionFailed] {
            let service = service(.init(status: 0, failure: code))
            await #expect(throws: BackendError.transport) { _ = try await service.counts(around: CrowdCell(row: 0, col: 0), radius: 1) }
        }
    }

    @Test func errorsCarryNothingIdentifying() {
        let errors: [BackendError] = [.http(status: 400), .rateLimited(retryAfter: 3), .malformed, .transport]
        for error in errors {
            let text = "\(error) \(String(reflecting: error)) \(error.localizedDescription)"
            #expect(!text.contains("http://") && !text.contains("https://"))
            #expect(!text.contains("stub-"))
        }
    }

    @Test func defaultSessionHasNoCookiesAndNoCache() {
        let configuration = BackendClient.sessionConfiguration(timeout: 8)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.httpShouldSetCookies == false)
        #expect(configuration.urlCache == nil)
        #expect(configuration.requestCachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(configuration.timeoutIntervalForRequest == 8)
        #expect(BackendConfiguration(baseURL: URL(string: "https://example.invalid")!).timeout == 8)
    }

    @Test func requestsDoNotHandleCookiesAndIgnoreCaches() throws {
        let client = BackendClient(configuration: BackendConfiguration(baseURL: URL(string: "https://example.invalid/api")!, apiKey: "k", timeout: 3), session: nil)
        let request = try client.makeRequest(method: "GET", path: ["healthz"], query: [], body: nil, contentType: nil)
        #expect(request.url?.absoluteString == "https://example.invalid/api/healthz")
        #expect(request.httpShouldHandleCookies == false)
        #expect(request.cachePolicy == .reloadIgnoringLocalAndRemoteCacheData)
        #expect(request.timeoutInterval == 3)
        #expect(request.value(forHTTPHeaderField: "X-FF-Key") == "k")
    }
}
