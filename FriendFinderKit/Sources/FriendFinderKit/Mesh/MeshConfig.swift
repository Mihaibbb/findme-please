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

    /// Dedup cache size. Bitchat: `TransportConfig.messageDedupMaxCount` (1000), far too
    /// small here: a frame stays valid for the whole 240 s skew window (rule 3), and one
    /// link may deliver up to `inboundBurst + inboundFramesPerSecond * 240` = 14 520 frames
    /// in that time. 2^14 keeps a live entry from being evicted by one flooding link, so a
    /// replay inside the window is still a duplicate. Keys are 24-byte `MeshMessageID`s;
    /// the full cache costs about 3 MB (dictionary plus eviction history).
    var dedupMaxCount: Int = 16_384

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

    /// Per-link inbound token bucket: frames over it are dropped before decoding.
    /// New: Bitchat has no equivalent, because it does not relay unsigned frames
    /// (docs/PLAN.md D6). Sized above honest traffic in a crowd: a neighbour relays
    /// every member's frames to us, and 50 phones sending a position every 3 s plus
    /// catch-up frames on new links come to roughly 20–30 frames/s on one link.
    var inboundFramesPerSecond: Double = 60
    var inboundBurst: Double = 120

    /// Relay budget per ingress link: an accepted frame over it is still delivered
    /// upward but not relayed, so one flooding neighbour cannot fill every other
    /// link. New, not from Bitchat.
    var relayFramesPerSecondPerLink: Double = 20
    var relayBurstPerLink: Double = 40

    /// Relay budget per originating `senderID`, on top of the per-link one. An honest
    /// phone sends a position every 3 s, a profile with every 20th, and a position and
    /// a profile per new link; 2 frames/s with a burst of 6 covers that with room to
    /// spare. New, not from Bitchat.
    var relayFramesPerSecondPerSender: Double = 2
    var relayBurstPerSender: Double = 6

    /// Most senders whose relay budget is tracked; the least recently used is evicted
    /// (a sender seen again starts with a full bucket).
    var maxRelaySendersTracked: Int = 512

    /// Shortest time between two accepted session changes in `hello` on one link
    /// that is already bound. Repeats within it are ignored, so a link cannot cause
    /// a storm of `.ready` (each makes the engine send two frames). A phone relaunched
    /// by iOS state restoration can still come back on the same link with a new
    /// session. New, not from Bitchat.
    var minSessionChangeInterval: TimeInterval = 5

    /// WIRE_FORMAT §1. Bitchat has no equivalent: it fragments instead.
    var maxFrameSize: Int = MeshFrame.maxEncodedSize

    static let standard = MeshConfig()
}
