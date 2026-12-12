import Foundation
import FriendFinderKit

/// An `InternetTransport` over our own backend (API version 1):
/// `POST /v1/groups/{tag}/packets` and `GET /v1/groups/{tag}/packets?since=<ms>`.
///
/// Packets are opaque encrypted bytes; the server stores them for 10 minutes. No retries:
/// the caller already retries on its own schedule. Errors are `BackendError`.
public final class HTTPInternetTransport: InternetTransport {
    /// Packet sizes the server accepts.
    public static let packetSizeRange = 1...256

    private let client: BackendClient

    /// - Parameter session: injected for tests; by default an ephemeral session without
    ///   cookies or cache, owned by this transport.
    public init(configuration: BackendConfiguration, session: URLSession? = nil) {
        self.client = BackendClient(configuration: configuration, session: session)
    }

    public func publish(_ packet: Data, group: GroupTag) async throws {
        guard Self.packetSizeRange.contains(packet.count) else { throw BackendError.malformed }
        _ = try await client.send(
            method: "POST",
            path: Self.path(for: group),
            body: packet,
            contentType: "application/octet-stream"
        )
    }

    public func fetch(group: GroupTag, since: Date) async throws -> [Data] {
        let data = try await client.send(
            method: "GET",
            path: Self.path(for: group),
            query: [URLQueryItem(name: "since", value: String(since.unixMilliseconds))]
        )
        guard let response = try? JSONDecoder().decode(PacketsResponse.self, from: data) else {
            throw BackendError.malformed
        }
        return try response.packets.map { encoded in
            guard let packet = Data(base64Encoded: encoded) else { throw BackendError.malformed }
            return packet
        }
    }

    static func path(for group: GroupTag) -> [String] {
        ["v1", "groups", group.hexString, "packets"]
    }

    private struct PacketsResponse: Decodable {
        let now: Int64
        let packets: [String]
    }
}
