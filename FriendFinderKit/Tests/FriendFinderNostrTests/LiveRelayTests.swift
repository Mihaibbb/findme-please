import Foundation
import FriendFinderKit
import Testing
@testable import FriendFinderNostr

/// Talks to the real default relays. Skipped unless `FF_LIVE_RELAYS=1`.
/// Sends only random bytes under a random group tag. Prints one line per relay and kind;
/// a relay refusing is a finding, not a test failure.
@Suite(
    "Live relays",
    .enabled(if: ProcessInfo.processInfo.environment["FF_LIVE_RELAYS"] == "1"),
    .serialized
)
struct LiveRelayTests {
    /// Bitchat's courier-drop kind, then a regular kind no NIP assigns, to see
    /// whether a kind of our own would also be accepted.
    static let kinds = [1401, 4313]

    @Test(arguments: kinds)
    func publishAndFetchBackOnEachDefaultRelay(kind: Int) async throws {
        for url in NostrTransportConfiguration.demo.relayURLs {
            print("LIVE \(await roundTrip(url: url, kind: kind))")
        }
    }

    private func roundTrip(url: URL, kind: Int) async -> String {
        var configuration = NostrTransportConfiguration.demo
        configuration.relayURLs = [url]
        configuration.eventKind = kind
        configuration.publishTimeout = 10
        configuration.firstFetchTimeout = 5
        let transport = NostrInternetTransport(configuration: configuration)
        let line = await roundTrip(transport: transport, host: url.relayHost, kind: kind)
        await transport.shutdown()
        return line
    }

    private func roundTrip(transport: NostrInternetTransport, host: String, kind: Int) async -> String {
        let group = GroupTag(rawValue: UInt64.random(in: 1...UInt64.max))
        let packet = Data((0..<83).map { _ in UInt8.random(in: 0...255) })
        let started = Date()

        do {
            try await transport.publish(packet, group: group)
        } catch let NostrTransportError.noRelayAccepted(reasons) {
            return "\(host) kind \(kind): REFUSED: \(reasons.joined(separator: "; "))"
        } catch {
            return "\(host) kind \(kind): publish error: \(error)"
        }
        let accepted = Date().timeIntervalSince(started)

        for _ in 0..<5 {
            let packets = (try? await transport.fetch(group: group, since: started.addingTimeInterval(-60))) ?? []
            if packets.contains(packet) {
                let roundTrip = Date().timeIntervalSince(started)
                return "\(host) kind \(kind): accepted in \(ms(accepted)), fetched back, round trip \(ms(roundTrip))"
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        let status = await transport.relayStatuses().first?.lastError ?? "none"
        return "\(host) kind \(kind): accepted in \(ms(accepted)) but NOT fetched back within ~10 s (last error: \(status))"
    }

    private func ms(_ seconds: TimeInterval) -> String {
        "\(Int((seconds * 1000).rounded())) ms"
    }
}
