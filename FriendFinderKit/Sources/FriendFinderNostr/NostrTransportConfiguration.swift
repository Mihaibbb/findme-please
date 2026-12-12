import Foundation

/// Settings for `NostrInternetTransport`.
public struct NostrTransportConfiguration: Sendable {
    /// The relays every packet is published to and every group is fetched from.
    public var relayURLs: [URL]
    /// The event kind. It must be a stored (regular) kind: relays do not keep
    /// ephemeral kinds (20000–29999), so a later fetch would find nothing.
    public var eventKind: Int
    /// How long a packet lives: the NIP-40 `expiration` tag and the age at which
    /// received packets are dropped.
    public var expiration: TimeInterval
    /// How long `publish` waits for one relay to accept the packet.
    public var publishTimeout: TimeInterval
    /// How long the first `fetch` for a group waits for stored packets
    /// (end of stored events from one relay) before returning what it has.
    public var firstFetchTimeout: TimeInterval

    /// The demo settings: Bitchat's default relays and a kind of our own, 4313, which no
    /// NIP assigns. All four relays accepted it in the live test of 12 Dec 2026. Bitchat's
    /// "courier drop" kind (1401) is avoided so our packets do not mix with its users'.
    public init() {
        // Bitchat's built-in relays (bitchat/Nostr/NostrRelayManager.swift @ 669d5ea, lines 58–65).
        self.relayURLs = [
            "wss://relay.damus.io",
            "wss://nos.lol",
            "wss://relay.primal.net",
            "wss://offchain.pub"
        ].compactMap(URL.init(string:))
        self.eventKind = 4313
        self.expiration = 600
        self.publishTimeout = 5
        self.firstFetchTimeout = 3
    }

    public static let demo = NostrTransportConfiguration()
}

public enum NostrTransportError: Error, Sendable, Equatable {
    /// No relay accepted the packet in time. Each reason names its relay.
    case noRelayAccepted(reasons: [String])
    /// The packet is larger than a relay would hand back (256 bytes).
    case packetTooLarge
}
