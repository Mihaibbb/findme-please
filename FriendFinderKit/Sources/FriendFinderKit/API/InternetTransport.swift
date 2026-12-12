import Foundation

/// A relay over the internet, supplied by the host app.
///
/// A packet is an opaque encrypted blob of a few dozen bytes; the server cannot read it.
/// The server keeps each packet for at most 10 minutes and keeps no history.
/// `fetch` may return duplicates.
public protocol InternetTransport: Sendable {
    /// Uploads one packet for the group.
    func publish(_ packet: Data, group: GroupTag) async throws

    /// Downloads the packets stored for the group since `since`. May contain duplicates.
    func fetch(group: GroupTag, since: Date) async throws -> [Data]
}
