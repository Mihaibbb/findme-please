import Foundation

/// A `URLProtocol` that answers from a handler registered per host, so tests running in
/// parallel each get their own fake server. Records every request with its body.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Answer: Sendable {
        var status: Int
        var headers: [String: String] = [:]
        var body = Data()
        /// When set, the request fails with this error instead of answering.
        var failure: URLError.Code?
    }

    struct Recorded: Sendable {
        let request: URLRequest
        let body: Data
    }

    typealias Handler = @Sendable (URLRequest, Data) -> Answer

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    nonisolated(unsafe) private static var recorded: [String: [Recorded]] = [:]

    /// A unique host answered by `handler`, and a session that routes to it.
    static func server(_ handler: @escaping Handler) -> (baseURL: URL, host: String, session: URLSession) {
        let host = "stub-\(UUID().uuidString.lowercased()).test"
        lock.lock()
        handlers[host] = handler
        lock.unlock()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return (URL(string: "https://\(host)/base")!, host, URLSession(configuration: configuration))
    }

    static func requests(for host: String) -> [Recorded] {
        lock.lock()
        defer { lock.unlock() }
        return recorded[host] ?? []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(of: request)
        let host = request.url?.host ?? ""
        Self.lock.lock()
        let handler = Self.handlers[host]
        Self.recorded[host, default: []].append(Recorded(request: request, body: body))
        Self.lock.unlock()
        guard let handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let answer = handler(request, body)
        if let failure = answer.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
