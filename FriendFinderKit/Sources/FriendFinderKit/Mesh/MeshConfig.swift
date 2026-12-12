import Foundation

/// Every mesh constant in one place. Bitchat names refer to
/// `bitchat/Services/TransportConfig.swift` @ 669d5ea unless stated otherwise.
struct MeshConfig: Sendable {
    /// TTL of a frame this phone originates. Bitchat: `TransportConfig.messageTTLDefault`.
    /// Also the cap `RelayController` applies to any incoming TTL.
    var originTTL: UInt8 = 7

    /// Largest tolerated |sentAt − now| (WIRE_FORMAT §6 rule 3).
    /// Bitchat: `TransportConfig.bleMaxTimestampSkewMs` (120 000 ms).
    var maxTimestampSkewMillis: UInt64 = 120_000

    /// Dedup cache size. Bitchat: `TransportConfig.messageDedupMaxCount`.
    var dedupMaxCount: Int = 1000

    /// Dedup cache entry lifetime. Bitchat: `TransportConfig.messageDedupMaxAgeSeconds`.
    var dedupMaxAge: TimeInterval = 300

    /// Degree from which the dense TTL clamp applies. Bitchat: `TransportConfig.bleHighDegreeThreshold`.
    var highDegreeThreshold: Int = 6

    /// Relay jitter by degree, in milliseconds. Bitchat: the literals in the
    /// `switch degree` of `RelayController.decide` (bitchat/Services/RelayController.swift).
    var relayJitterDegree0to2Ms: ClosedRange<Int> = 10...40
    var relayJitterDegree3to5Ms: ClosedRange<Int> = 60...150
    var relayJitterDegree6to9Ms: ClosedRange<Int> = 80...180
    var relayJitterDegree10PlusMs: ClosedRange<Int> = 100...220

    /// Fragment and voice relay constants. Kept only so `RelayController.decide`
    /// stays unchanged; our frame types never take that branch.
    /// Bitchat: `bleFragmentRelayMinDelayMs`, `bleFragmentRelayMaxDelayMs`,
    /// `bleFragmentRelayTtlCap`, `bleFragmentRelayTtlCapDense`.
    var fragmentRelayMinDelayMs: Int = 8
    var fragmentRelayMaxDelayMs: Int = 25
    var fragmentRelayTtlCap: UInt8 = 7
    var fragmentRelayTtlCapDense: UInt8 = 5

    /// Whether a duplicate heard during the jitter window cancels the scheduled relay.
    /// Off: Bitchat excludes from this suppression the live types its gossip sync never
    /// stores (`BLEService+LinkEventsAndReception.swift`, "a leaf behind this node has no
    /// other way to get them"), and none of our frame types is ever synced.
    var cancelsRelayOnDuplicate: Bool = false

    /// When `cancelsRelayOnDuplicate` is on, a scheduled relay is cancelled by a
    /// duplicate from a new neighbour only when the degree is above this. Bitchat: `connectedPeerCount > 2` in
    /// `BLEReceivePipeline.shouldCancelScheduledRelayForDuplicate`.
    var cancelRelayOnDuplicateAboveDegree: Int = 2

    /// How long the links and neighbours that delivered a frame are remembered,
    /// to keep relays off them. Bitchat: `TransportConfig.bleIngressRecordLifetimeSeconds`.
    var ingressRecordLifetime: TimeInterval = 3

    /// If more relays than this are waiting, all are cancelled. Bitchat:
    /// `scheduledRelays.removeAllIfOverCapacity(512)` in BLEService+Maintenance.swift.
    var maxScheduledRelays: Int = 512

    /// Per-link inbound token bucket. New: Bitchat has no equivalent, because it
    /// does not relay unsigned frames (docs/PLAN.md D6).
    var inboundFramesPerSecond: Double = 20
    var inboundBurst: Double = 40

    /// WIRE_FORMAT §1. Bitchat has no equivalent: it fragments instead.
    var maxFrameSize: Int = MeshFrame.maxEncodedSize

    static let standard = MeshConfig()
}
