import Foundation

/// Where our own backend lives and how to talk to it.
public struct BackendConfiguration: Sendable {
    /// Every path of the API (`/healthz`, `/v1/...`) is appended to this URL.
    public var baseURL: URL
    /// Sent as `X-FF-Key` on every request when set and not empty.
    public var apiKey: String?
    /// Seconds a request may take before it fails with `BackendError.transport`.
    public var timeout: TimeInterval

    public init(baseURL: URL, apiKey: String? = nil, timeout: TimeInterval = 8) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.timeout = timeout
    }
}

/// Why a backend call failed. Carries no URL, tag, cell or token.
public enum BackendError: Error, Sendable, Equatable {
    /// The server answered with a non-2xx status other than 429.
    case http(status: Int)
    /// The server answered 429; `retryAfter` is its `Retry-After` in seconds, when given.
    case rateLimited(retryAfter: TimeInterval?)
    /// The answer, or the request asked for, does not fit the API.
    case malformed
    /// No answer: offline, timed out, TLS failure and the like.
    case transport
}

/// The HTTP plumbing shared by `HTTPInternetTransport` and `HTTPCrowdService`.
/// No cookies, no cache, no retries, no logging.
final class BackendClient: Sendable {
    static let apiKeyHeader = "X-FF-Key"

    let configuration: BackendConfiguration
    private let session: URLSession
    private let ownsSession: Bool

    init(configuration: BackendConfiguration, session: URLSession?) {
        self.configuration = configuration
        if let session {
            self.session = session
            self.ownsSession = false
        } else {
            self.session = URLSession(configuration: Self.sessionConfiguration(timeout: configuration.timeout))
            self.ownsSession = true
        }
    }

    deinit {
        if ownsSession { session.finishTasksAndInvalidate() }
    }

    /// An ephemeral configuration without cookies or a cache.
    static func sessionConfiguration(timeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        return configuration
    }

    /// Sends one request and returns the body of a 2xx answer; throws `BackendError` otherwise.
    func send(
        method: String,
        path: [String],
        query: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil
    ) async throws -> Data {
        let request = try makeRequest(method: method, path: path, query: query, body: body, contentType: contentType)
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

    func makeRequest(
        method: String,
        path: [String],
        query: [URLQueryItem],
        body: Data?,
        contentType: String?
    ) throws -> URLRequest {
        var url = configuration.baseURL
        for component in path { url.appendPathComponent(component) }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw BackendError.malformed
        }
        if !query.isEmpty { components.queryItems = query }
        guard let finalURL = components.url else { throw BackendError.malformed }

        var request = URLRequest(url: finalURL, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: configuration.timeout)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if let apiKey = configuration.apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: Self.apiKeyHeader)
        }
        if let body {
            request.httpBody = body
            if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}

extension Date {
    /// Whole Unix milliseconds, rounded down.
    var unixMilliseconds: Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded(.down))
    }

    init(unixMilliseconds: Int64) {
        self.init(timeIntervalSince1970: TimeInterval(unixMilliseconds) / 1000)
    }
}
