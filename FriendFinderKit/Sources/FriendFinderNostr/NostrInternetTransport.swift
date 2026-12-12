import Foundation
import FriendFinderKit

/// An `InternetTransport` over public Nostr relays, for the demo.
///
/// Each packet becomes one stored event (kind 1401 by default) tagged
/// `["x", <group tag hex>]` and `["expiration", <created_at + 600>]`, with the
/// packet as standard base64 content — Bitchat's "courier drop" pattern. Events are
/// signed with a throwaway key made when the transport is created, unrelated to
/// the group or the user. The transport never sees keys or plaintext.
///
/// `fetch(group:since:)` is served from a live subscription per group tag,
/// opened on the first fetch for that tag.
public final class NostrInternetTransport: InternetTransport {
    private let configuration: NostrTransportConfiguration
    private let scheduler: NostrScheduler
    private let pool: NostrRelayPool
    private let groups: NostrGroupSubscriptions
    private let key: BitSecp256k1.SchnorrPrivateKey

    public convenience init(configuration: NostrTransportConfiguration = .demo) {
        self.init(
            configuration: configuration,
            session: URLSessionRelaySession(),
            scheduler: SystemNostrScheduler(),
            jitterUnit: { Double.random(in: 0...1) }
        )
    }

    init(
        configuration: NostrTransportConfiguration,
        session: NostrRelaySessionProtocol,
        scheduler: NostrScheduler,
        jitterUnit: @escaping @Sendable () -> Double
    ) {
        self.configuration = configuration
        self.scheduler = scheduler
        self.pool = NostrRelayPool(
            relayURLs: configuration.relayURLs,
            session: session,
            scheduler: scheduler,
            jitterUnit: jitterUnit
        )
        self.groups = NostrGroupSubscriptions(
            pool: pool,
            scheduler: scheduler,
            eventKind: configuration.eventKind,
            retention: configuration.expiration,
            firstFetchTimeout: configuration.firstFetchTimeout
        )
        do {
            self.key = try BitSecp256k1.SchnorrPrivateKey()
        } catch {
            preconditionFailure("Could not generate a Nostr signing key: \(error)")
        }
    }

    deinit {
        let pool = pool
        Task { await pool.shutdown() }
    }

    /// Publishes the packet to every relay. Returns once one relay accepts it.
    /// Throws `NostrTransportError.noRelayAccepted` when none does within
    /// `publishTimeout`, and `.packetTooLarge` above 256 bytes.
    public func publish(_ packet: Data, group: GroupTag) async throws {
        guard packet.count <= NostrRelayConfig.maxPacketBytes else {
            throw NostrTransportError.packetTooLarge
        }
        let createdAt = scheduler.now()
        let expiresAt = Int(createdAt.timeIntervalSince1970) + Int(configuration.expiration)
        let event = try NostrEvent(
            pubkey: key.xonlyPublicKey.hexEncodedString(),
            createdAt: createdAt,
            kind: configuration.eventKind,
            tags: [
                ["x", group.hexString],
                ["expiration", String(expiresAt)]
            ],
            content: packet.base64EncodedString()
        ).sign(with: key)

        switch await pool.publish(event, timeout: configuration.publishTimeout) {
        case .accepted(let url):
            NostrLog.transport.debug("Published a packet; first accepted by \(url.relayHost, privacy: .public)")
        case .rejected(let reasons):
            NostrLog.transport.info("No relay accepted a packet (\(reasons.count, privacy: .public) reasons)")
            throw NostrTransportError.noRelayAccepted(reasons: reasons)
        }
    }

    /// The packets received for the group, created at or after `since`, oldest first.
    /// Packets older than `expiration` are not returned.
    public func fetch(group: GroupTag, since: Date) async throws -> [Data] {
        await groups.fetch(group: group, since: since)
    }

    /// The state of each configured relay, for diagnostics.
    public func relayStatuses() async -> [NostrRelayStatus] {
        await pool.statuses()
    }

    /// Closes every socket and subscription. The transport can be used again afterwards.
    public func shutdown() async {
        await groups.shutdown()
        await pool.shutdown()
    }
}
