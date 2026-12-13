import Foundation

/// The `FriendFinder` implementation: group state, location, packet sealing and the mesh.
///
/// Concurrency: one private serial queue owns every mutable property. Public synchronous
/// methods enter it with `queue.sync`; callbacks from the mesh, the internet courier,
/// location and environment hop onto it with `queue.async`. Code on the queue may call
/// `MeshRelay`, `InternetCourier`, the link layer and the location source synchronously:
/// none of them ever waits on this queue, and every handler this engine registers only
/// hops with `async`.
///
/// Transports: every frame the engine builds goes to Bluetooth. When the dependencies carry
/// an `InternetTransport`, an `InternetCourier` also publishes this phone's frames (every
/// profile and ping; a position when `InternetPositionCadence` says so), uploads every frame
/// the mesh hears as a bridge, and fetches the group's frames. Outgoing frames go through
/// `broadcast(_:toInternet:)`; incoming ones, whatever carried them, through
/// `ingest(_:source:at:)`. A frame fetched from the internet is never sent over Bluetooth
/// and never offered to the bridge (docs/DECISIONS.md 15: the bridge goes one way).
///
/// Pings ("come to me"): `ping(_:)` sends three copies 1.5 s apart, each a fresh frame,
/// over Bluetooth and the internet. A ping addressed to this phone emits
/// `FriendFinderEvent.pingReceived` at most once per sender per 10 s, so the copies
/// collapse into one event; a ping addressed to someone else is ignored here (the mesh still
/// relays it). Neither sharing nor a pause is checked on either side.
///
/// Sending: one function, `sendPositionIfDue(_:)`, decides whether a position is due (the
/// last one went out at least one interval ago). The repeating timer calls it, and so do
/// every location fix and every accepted group frame: when iOS throttles or suspends the
/// process the timer runs late, and those wakes still drive a send. They never make
/// positions go out more often than the interval.
///
/// Crowd density: with a `CrowdService` the engine owns
/// a `CrowdReporter`, started and stopped with the engine and fed every location fix (nil when
/// location is denied or restricted or the fix is older than `maxFixAge`). It reports only
/// while the user's crowd consent is on and location is permitted; it fetches counts either
/// way, and its snapshots go to `crowd`. Crowd reporting needs no group and is independent of
/// `setSharing`. Separately, `MeshRelay` counts the distinct sender sessions heard in the last
/// 60 s; the engine copies that count into `status.nearbyPhoneCount` on each tick.
///
/// Announcements (WIRE_FORMAT §2 and §11): with an organizer public key in the configuration,
/// every announcement part that arrives (a mesh frame of type `announcement`, or a part the
/// `VenueSync` fetched) is verified with that key and kept in an `AnnouncementStore`; a part
/// that completes an announcement emits `announcementReceived` and updates `announcements`.
/// The event comes once per announcement per install: the IDs already reported, and those this
/// phone sent, are kept in the stored state (`PersistedState.notifiedAnnouncements`, at most
/// `maxNotifiedAnnouncements`, each until its announcement expires). While the store cannot be
/// read the events wait; once it is read, only the announcements not in the stored list are
/// reported. An announcement leaves `announcements` at its expiry, running or stopped: one
/// scheduler job is armed for the next expiry. Without a key every part is ignored, and the mesh still
/// relays the frames. Parts spread without signal: every valid announcement goes to each new
/// neighbour on its link, and every `announcementResendInterval` (plus up to
/// `announcementResendJitter`) to all links; only the newest `announcementResendLimit` are
/// sent again, a round less than `announcementResendMinimumGap` after the last one is
/// skipped, and each copy is a fresh frame around the same signed bytes. The mesh drops a
/// part it has already seen (`AnnouncementContentRecord`, WIRE_FORMAT §6 rule 4a), so a copy
/// never floods the mesh again: every part that verifies is held as seen until it expires
/// (`MeshRelay.holdAnnouncementContent`), and every part this phone sends refreshes that. New
/// parts fetched from the venue service also go out over Bluetooth at once: a phone with
/// signal carries them to phones without.
///
/// `announcements` lists only what is valid now, at all times: expired ones are dropped on
/// every tick while running, on every read of the list and new subscription, and by the
/// expiry job (running or stopped).
///
/// Meeting point ("Ne vedem aici", WIRE_FORMAT §13): while in a group the engine owns one
/// `MeetingPointBoard`, built on create, join and restore and dropped on leave. A local set or
/// clear goes out at once and twice more (the board's burst), each copy a fresh frame over
/// Bluetooth and the internet, like a ping. Incoming type `0x14` frames skip the friend table
/// (its replay rule is per member and type, while the frame's sender is not the member who set
/// the point): the board orders and deduplicates by `(setAt, setBy)`. The board is ticked by the
/// engine tick (every `bluetoothSendInterval`), and a new neighbour or a new member wakes it
/// within 3 s. The held record is kept in `PersistedState.Group.meetingPoint`. `meetingPoint`
/// publishes when the shown point changes or expires, running or stopped.
///
/// Seeking ("te caută" and "a văzut", WIRE_FORMAT §14): while in a group the engine owns one
/// `SeekBoard`, created on create, join and restore and dropped on leave; nothing of it is
/// stored. `startSeeking` (running, in a group) sends "seeking" as a burst of three copies
/// 1.5 s apart, the engine tick sends it again every 15 s until the friend reports "seen", the
/// user stops, or ten minutes pass. A "seeking" packet addressed to this phone is ignored when
/// its frame is more than `maxSeekAge` old (a copy held by a server); otherwise it becomes an
/// `IncomingSeek` and, once per search, `seekReceived`. `acknowledgeSeek` sends "seen" as a
/// burst. Neither sharing nor a pause is checked, on either side. Seek frames go through the
/// friend table like pings (rule 6 applies).
///
/// Precision finding (UWB, WIRE_FORMAT §15): the engine owns the radio (`PrecisionRanging`) and,
/// in a group, one `PrecisionSession`, rebuilt when the group changes. The session's packets
/// are sealed under the group key as frames of type `0x13` with `ttl` `precisionTTL`, so they
/// reach direct neighbours and at most one relay, and are sent over Bluetooth only: they never
/// go to the courier or the bridge, and a precision frame that arrives from the internet is
/// dropped. An incoming packet reaches the session only when it is addressed to this phone,
/// comes from a member this phone has heard (a friend), is at most `maxPrecisionAge` old and
/// within a per-sender rate; an offer is also declined while sharing is paused. The session is
/// told when the app goes to the background and returns, from the lifecycle hooks and from
/// `AppEnvironment.isAppActive` (checked on every tick and packet), so it declines offers in the
/// background. Ranging events hop onto the queue with their generation. State goes to
/// `precision` at every change; stopping the engine ends the attempt.
///
/// Heading: compass readings from the location source reach `me` at most once per
/// `headingPublishInterval` (later readings replace a waiting one; a fix is published at once
/// and carries the newest reading, so a heading never delays or reorders a fix). Heading
/// updates run while location runs and the app is in the foreground. A run of unusable
/// readings keeps the last direction for `headingUnusableGrace`, then the heading is nil; it
/// is nil at once when the device has none, when location is refused and when the engine
/// stops.
///
/// Organizer mode: `unlockOrganizer(code:)` derives `OrganizerCredentials` and compares their
/// public key with the configured one; the code is then kept in the stored state until
/// `lockOrganizer()`, even when a later build has no key or another one (organizer mode is then
/// off, the code kept). An unlock or lock made while the store cannot be read wins over the
/// stored code once it is read. `sendAnnouncement` signs, stores and sends at once and again after 2 s
/// and 6 s, and hands the parts to `VenueSync` for upload. Place edits and statistics go
/// through `VenueSync` with the credentials' backend token: the code itself never leaves
/// the engine, and is never logged.
///
/// Storage: when the store cannot be read (`GroupStoreLoad.unavailable`, for example before
/// the first unlock after a boot) the engine comes up with no group and saves nothing,
/// so it cannot overwrite the real state. It loads again on `start()`, on every tick while
/// running, when protected data becomes available and when the app becomes active; once a
/// load succeeds it resumes as `init` would have, keeping what must not be lost: an organizer
/// unlock or lock made in the meantime, and the announcements notified or sent in the meantime.
final class FriendFinderEngine: FriendFinder, @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable or thread-safe.

    struct Dependencies {
        var link: LinkLayer
        var location: LocationSource
        var store: GroupStore
        var environment: AppEnvironment
        var clock: WallClock
        /// Drives the send tick; also handed to `MeshRelay` for relay jitter.
        var scheduler: MeshScheduler
        /// Where packets travel when there is signal; nil means Bluetooth only.
        var internet: (any InternetTransport)?
        /// Where crowd reports go and counts come from; nil means no crowd counts.
        var crowd: (any CrowdService)? = nil
        var crowdConfig: CrowdConfig = .standard
        /// The UWB radio for precision finding; nil takes `makePrecisionRanging()` (Nearby
        /// Interaction on iOS, none on macOS).
        var ranging: (any PrecisionRanging)? = nil
        /// Places, backend announcements and organizer statistics; nil means none.
        var venue: (any VenueService)? = nil
        var venueConfig: VenueSyncConfig = .standard
        /// The extra delay of each announcement re-send round, in 0...`announcementResendJitter`
        /// (clamped). Random by default; tests fix it.
        var announcementJitter: @Sendable () -> TimeInterval = {
            TimeInterval.random(in: 0...FriendFinderEngine.announcementResendJitter)
        }
        /// Where Drop Sync keeps the DJ code (FriendFinderEngine+Drop.swift).
        var dropAccessStore: any DropAccessStore = KeychainDropAccessStore()
        /// Whether Drop Sync asks its neighbours for their time (clock correction). Off by
        /// default so unit tests see no extra traffic; `FriendFinderFactory` turns it on.
        var dropClockSync = false
    }

    /// Group-level fate of the frames handed to `ingest`. For tests and diagnostics.
    struct GroupCounters: Equatable, Sendable {
        /// Applied to the friend table.
        var accepted = 0
        /// Another group's tag, or this phone is in no group. Still relayed by the mesh.
        var otherGroup = 0
        /// Our tag, but the sealed box did not open.
        var decryptFailures = 0
        /// Opened, but the plaintext did not decode.
        var malformed = 0
        /// WIRE_FORMAT §6 rule 6.
        var replayed = 0
        /// WIRE_FORMAT §6 rule 5.
        var fromTheFuture = 0
        /// WIRE_FORMAT §6 rule 7: from the internet and older than 600 s.
        var tooOld = 0
        /// Carried this phone's own member ID.
        var ownPackets = 0
        /// A copy of a member's newest packet over a better transport: only the source changed.
        var sourceUpgrades = 0
        /// Pings addressed to another member: decrypted, then ignored.
        var pingsForOthers = 0
        /// `pingReceived` events emitted.
        var pingEvents = 0
        /// Pings sent more than `maxPingAge` before they arrived: ignored.
        var stalePings = 0
        /// Meeting point records that became the held one (set, moved or cleared by a member).
        var meetingPoints = 0
        /// Seek packets addressed to another member: decrypted, then ignored.
        var seeksForOthers = 0
        /// "Seeking" packets sent more than `maxSeekAge` before they arrived: ignored.
        var staleSeeks = 0
    }

    /// The fate of the announcement parts that reached the engine. For tests and diagnostics.
    struct AnnouncementCounters: Equatable, Sendable {
        /// No organizer public key is configured: the part was not even decoded.
        var ignoredWithoutKey = 0
        /// Malformed, or the signature did not verify with the configured key.
        var invalid = 0
        /// Already held (the same signed content).
        var duplicates = 0
        /// Kept; its announcement still lacks parts.
        var stored = 0
        /// Completed an announcement.
        var completed = 0
        /// Refused by `AnnouncementStore` (expired, inconsistent, bad text, store full).
        var rejected = 0
        /// `announcementReceived` events emitted.
        var events = 0
        /// Re-send rounds to all links that sent something.
        var rounds = 0
        /// Rounds skipped because the last one was less than the minimum gap ago.
        var roundsSkipped = 0
        /// Announcement frames this engine handed to the mesh (first sends, copies and re-sends).
        var framesSent = 0
    }

    /// What asked for a position send.
    enum SendTrigger: Sendable, Equatable {
        /// The repeating timer.
        case timer
        /// A new location fix.
        case locationFix
        /// A group frame was accepted (a neighbour's traffic woke the process).
        case groupFrame
    }

    /// A fix older than this is not sent: positions carry "no fix" instead.
    static let maxFixAge: TimeInterval = 60
    /// Lower bounds applied to the configuration's intervals.
    static let minimumBluetoothSendInterval: TimeInterval = 0.5
    static let minimumInternetInterval: TimeInterval = 1
    /// WIRE_FORMAT §6 rule 7: a frame from the internet older than this is ignored.
    static let maxInternetPacketAge: TimeInterval = 600
    /// A ping goes out this many times, each copy a fresh frame, this far apart.
    static let pingCopies = 3
    static let pingCopyInterval: TimeInterval = 1.5
    /// At most one `pingReceived` event per sender per this many seconds.
    static let pingEventInterval: TimeInterval = 10
    /// Senders remembered for `pingEventInterval`; beyond this, the oldest are forgotten.
    private static let pingSendersTracked = 64
    /// A repeated crowd failure line is logged at most this often.
    private static let crowdFailureLogInterval: TimeInterval = 300
    /// A "seeking" packet sent longer ago than this when it arrives is ignored, like a ping.
    static let maxSeekAge: TimeInterval = 30
    /// A precision packet sent longer ago than this when it arrives is ignored.
    static let maxPrecisionAge: TimeInterval = 30
    /// Precision frames go this far: direct neighbours, and one relay at most (a relay sends
    /// them on with `ttl` 1, which nobody relays again).
    static let precisionTTL: UInt8 = 2
    /// At most this many precision packets are taken from one member per `precisionWindow`
    /// (an offer is up to 8 parts, repeated every 3 s for 15 s).
    static let precisionPacketsPerWindow = 60
    static let precisionWindow: TimeInterval = 10
    /// A new offer (a nonce this member did not use last) is taken at most this often per member.
    static let precisionOfferSpacing: TimeInterval = 3
    /// A ping sent longer ago than this when it arrives is ignored (a ping held by a server
    /// and delivered minutes later must not call anyone over).
    static let maxPingAge: TimeInterval = 30
    /// At most one profile per this many seconds is published because a member whose name
    /// is unknown sent a packet.
    static let unknownMemberProfileInterval: TimeInterval = 30
    /// While in no group, `hello` is repeated on every open link this often, so neighbours
    /// keep counting this phone in `nearbyPhoneCount` (their window is 60 s).
    static let helloRepeatInterval: TimeInterval = 30
    /// Announcement re-send rounds: every 120 s plus up to 20 s of jitter, never two within
    /// 60 s, and only the newest 8 announcements.
    static let announcementResendInterval: TimeInterval = 120
    static let announcementResendJitter: TimeInterval = 20
    static let announcementResendMinimumGap: TimeInterval = 60
    static let announcementResendLimit = 8
    /// An announcement this phone sends goes out at once and again after these delays.
    static let announcementCopyDelays: [TimeInterval] = [2, 6]
    /// Announcements remembered as reported or sent (`PersistedState.notifiedAnnouncements`).
    static let maxNotifiedAnnouncements = 128
    /// Events each `events` reader keeps while it is busy, newest kept. One block on the queue
    /// completes at most `AnnouncementStore.defaultCapacity` announcements (one fetch filling
    /// the store); this holds two such bursts plus a ping from every sender tracked.
    static let eventsBufferSize = 2 * AnnouncementStore.defaultCapacity + pingSendersTracked
    /// A round of meeting point resends skips the internet when a copy came from there less
    /// than this long ago: another member refreshes it, and the backend keeps few packets.
    static let meetingInternetQuietTime: TimeInterval = 90
    /// Heading changes reach `me` at most this often; a fix never waits for it.
    static let headingPublishInterval: TimeInterval = 0.1
    /// Only unusable compass readings for this long: the heading becomes nil.
    static let headingUnusableGrace: TimeInterval = 5
    /// A proximity change reaches the friends stream at most this often.
    static let proximityPublishInterval: TimeInterval = 1
    /// The timer may send this fraction of an interval early: it runs on the uptime clock
    /// while sends are timed on the wall clock, and the two drift apart slightly.
    private static let timerSlackFraction = 0.1

    /// A later copy of a seek packet, still waiting to be sent.
    private struct PendingSeekCopy {
        let work: MeshScheduledWork
        let kind: SeekPacket.Kind
    }

    private struct GroupContext {
        let key: GroupKey
        let cipher: GroupCipher
        let memberID: FriendID
    }

    private static let logCapacity = 200
    private static let decryptFailureLogInterval: TimeInterval = 60
    private static let timestampStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// The configuration in use: the one given at init with its intervals clamped
    /// (`effectiveConfiguration`). The internet transport reads its intervals here.
    let configuration: FriendFinderConfiguration
    private let link: LinkLayer
    private let location: LocationSource
    private let store: GroupStore
    private let environment: AppEnvironment
    private let clock: WallClock
    /// Times the ping copies.
    private let scheduler: MeshScheduler
    /// Present when the dependencies carry an `InternetTransport`.
    private let courier: InternetCourier?
    /// Present when the dependencies carry a `CrowdService`.
    private let crowdReporter: CrowdReporter?
    /// Present when the dependencies carry a `VenueService`.
    private let venueSync: VenueSync?
    /// The configured organizer public key; nil when none, or not a valid key.
    private let organizerKey: OrganizerPublicKey?
    private let announcementJitter: @Sendable () -> TimeInterval
    private let mesh: MeshRelay
    /// The UWB radio; shared by every session this engine builds.
    private let ranging: any PrecisionRanging
    /// Drop Sync state and rules (FriendFinderEngine+Drop.swift). Has its own queue.
    let dropSync: DropSyncHub
    private let tickTimer: RepeatingTick
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.engine")

    private let friendsOut: Broadcaster<[FriendState]>
    private let meOut: Broadcaster<SelfState>
    private let eventsOut: Broadcaster<FriendFinderEvent>
    private let statusOut: Broadcaster<FriendFinderStatus>
    private let diagnosticsOut: Broadcaster<Diagnostics>
    private let crowdOut: Broadcaster<CrowdSnapshot>
    private let announcementsOut: Broadcaster<[Announcement]>
    // WIRING: pairing. The engine must publish the phase of its `PairingSession` here.
    private let pairingOut = Broadcaster<PairingPhase>(initial: .idle, replaysLatest: true, bufferSize: 1)
    private let placesOut: Broadcaster<PlacesSnapshot>
    private let meetingPointOut: Broadcaster<MeetingPoint?>
    private let seekingOut: Broadcaster<SeekState?>
    private let precisionOut: Broadcaster<PrecisionState>
    private let incomingSeeksOut: Broadcaster<[IncomingSeek]>

    // MARK: Queue-confined state

    private var persisted: PersistedState
    private var group: GroupContext?
    private var friendTable: FriendTable
    /// False after a load reported the store unavailable, until a later load succeeds.
    /// While false, `save()` does nothing.
    private var storeReadable: Bool
    private var isRunning = false
    /// Bumped on every start and stop, so a tick from an earlier run does nothing.
    private var runGeneration: UInt64 = 0
    /// Positions broadcast in this run; every Nth one carries a profile too.
    private var positionSends = 0
    /// When the last position was broadcast, or when the run started (wall clock).
    private var lastPositionSendAt: Date?
    private var bluetooth: BluetoothStatus
    private var locationPermission: LocationPermission
    private var readyLinks: [LinkID: SessionID] = [:]
    private var selfState: SelfState
    private var diagnosticsValue = Diagnostics()
    private var recentLog: [String] = []
    private var groupCounters = GroupCounters()
    private var lastBluetoothFrameAt: Date?
    private var unreportedDecryptFailures = 0
    private var lastDecryptFailureReport: Date?
    private var internetCadence: InternetPositionCadence
    /// The courier's reachability as last logged.
    private var loggedReachability = InternetReachability.unknown
    /// The ping copies still to send, by an ID of their own.
    private var pendingPingCopies: [UInt64: MeshScheduledWork] = [:]
    private var nextPingCopyID: UInt64 = 0
    /// When the last `pingReceived` event was emitted, per sender (this phone's clock).
    private var lastPingEventAt: [FriendID: Date] = [:]
    /// `MeshRelay.recentSenderCount()` as of the last tick.
    private var nearbyPhoneCount = 0
    /// Whether the crowd reporter was last given a fix (rather than nil).
    private var crowdHasFix = false
    /// When each crowd failure line was last logged. The lines come from a small fixed set
    /// (kind and error type); the table is cleared if it ever grows past a few entries.
    private var crowdFailureLoggedAt: [String: Date] = [:]
    /// While stopped with a timed share or pause: the job that flips it on time.
    private var sharingFlipWork: MeshScheduledWork?
    private var sharingFlipGeneration: UInt64 = 0
    /// Whether the courier was reachable at its last status change in this run.
    private var courierReachableInRun = false
    /// When a profile was last published because a member with no known name sent a packet.
    private var lastUnknownMemberProfileAt: Date?
    /// When `hello` was last repeated (in no group).
    private var lastHelloRepeatAt: Date?
    /// The unlocked organizer credentials; nil while locked. Never logged.
    private var organizer: OrganizerCredentials?
    private var announcementStore = AnnouncementStore()
    /// The list last given to `announcementsOut`.
    private var publishedAnnouncements: [Announcement] = []
    /// Announcements completed while the store could not be read: their events wait until it
    /// can, to be checked against the stored list. At most `maxNotifiedAnnouncements`.
    private var heldAnnouncementEvents: [Announcement] = []
    /// Organizer mode was unlocked or locked while the store could not be read: that choice
    /// wins over the stored code once it is read.
    private var organizerChangedWhileUnreadable = false
    /// While a batch of announcements is taken in: `noteCompleted` leaves the save to the end
    /// of the batch and sets `notifiedUnsaved` instead.
    private var savingNotifiedLater = false
    private var notifiedUnsaved = false
    /// The job that removes the next announcement from `announcements` at its expiry.
    private var announcementExpiryWork: MeshScheduledWork?
    private var announcementExpiryGeneration: UInt64 = 0
    private var announcementCounters = AnnouncementCounters()
    /// When the last re-send round to all links went out (wall clock).
    private var lastAnnouncementRoundAt: Date?
    private var announcementRoundWork: MeshScheduledWork?
    /// The later copies of announcements this phone sent, by an ID of their own.
    private var pendingAnnouncementCopies: [UInt64: MeshScheduledWork] = [:]
    private var nextAnnouncementCopyID: UInt64 = 0
    /// The heading `selfState` shows once the next publish is allowed: the last usable reading,
    /// or nil.
    private var headingTarget: HeadingReading?
    /// When `me` last published (wall clock).
    private var lastSelfPublishAt: Date?
    /// The publish of a heading change that came less than `headingPublishInterval` after
    /// the last one.
    private var headingPublishWork: MeshScheduledWork?
    private var headingPublishGeneration: UInt64 = 0
    /// Since the first of a run of unusable readings; nil after a usable one.
    private var headingUnusableSince: Date?
    private var headingUnusableWork: MeshScheduledWork?
    private var headingUnusableGeneration: UInt64 = 0
    /// Values given to `me`. For tests.
    private var selfPublishCount = 0
    private var friendsPublishCount = 0
    /// The group's meeting point; nil while in no group. Holds a coordinate: never logged.
    private var meetingBoard: MeetingPointBoard?
    /// The later copies of a meeting point this phone set or cleared, by an ID of their own.
    private var pendingMeetingCopies: [UInt64: MeshScheduledWork] = [:]
    private var nextMeetingCopyID: UInt64 = 0
    /// The job that publishes the end of the shown point at its expiry (running or stopped).
    private var meetingExpiryWork: MeshScheduledWork?
    private var meetingExpiryGeneration: UInt64 = 0
    /// The job that ticks the board when `memberAppeared` asked for a send.
    private var meetingWakeWork: MeshScheduledWork?
    private var meetingWakeGeneration: UInt64 = 0
    /// The precision finding state machine of the current group; nil in no group.
    private var precisionSession: PrecisionSession?
    /// Whether the session was last told the app is in the foreground.
    private var precisionSessionActive = true
    private var precisionInbound: [FriendID: PrecisionInboundWindow] = [:]
    private var lastPrecisionOffer: [FriendID: (nonce: UInt32, at: Date)] = [:]
    private var precisionCounters = PrecisionCounters()
    /// The group's seek state; nil while in no group.
    private var seekBoard: SeekBoard?
    /// The later copies of a seek packet this phone sent, by an ID of their own.
    private var pendingSeekCopies: [UInt64: PendingSeekCopy] = [:]
    private var nextSeekCopyID: UInt64 = 0
    /// The job that drops the next incoming search at its expiry (running or stopped).
    private var seekExpiryWork: MeshScheduledWork?
    private var seekExpiryGeneration: UInt64 = 0
    /// When a meeting point record last arrived from the internet or a bridge (this phone's clock).
    private var lastMeetingPointFromInternetAt: Date?
    /// Which link belongs to which friend, and the signal of each link. Never logged.
    private var proximityBook = ProximityBook()
    /// What the friends stream last carried of the proximity data.
    private var publishedProximity = ProximitySignature()
    /// When a proximity change last made the friends stream publish (this phone's clock).
    private var lastProximityPublishAt: Date?
    private var proximityPublishWork: MeshScheduledWork?
    private var proximityPublishGeneration: UInt64 = 0
    /// The links the link layer was last told to read often.
    private var signalPriorityLinks: Set<LinkID> = []
    /// The position borrowed from a friend, while one is. Holds a coordinate: never logged.
    private var borrowedPosition: BorrowedPosition?

    // MARK: - Init

    /// Builds the engine. When the stored state says the engine was running and there is a
    /// group, the mesh, location and the tick start before this returns, without asking for
    /// any permission (state restoration after a relaunch by iOS).
    ///
    /// When the store is unavailable the engine comes up with no group and does not save
    /// until a later load succeeds (see the type's documentation).
    init(configuration: FriendFinderConfiguration, dependencies: Dependencies) {
        let effective = Self.effectiveConfiguration(configuration)
        self.configuration = effective
        self.link = dependencies.link
        self.location = dependencies.location
        self.store = dependencies.store
        self.environment = dependencies.environment
        self.clock = dependencies.clock
        self.scheduler = dependencies.scheduler
        self.courier = dependencies.internet.map { transport in
            InternetCourier(
                transport: transport,
                clock: dependencies.clock,
                scheduler: dependencies.scheduler,
                config: InternetCourierConfig(effective)
            )
        }
        self.crowdReporter = dependencies.crowd.map { service in
            CrowdReporter(
                service: service,
                clock: dependencies.clock,
                scheduler: dependencies.scheduler,
                config: dependencies.crowdConfig
            )
        }
        self.venueSync = dependencies.venue.map { service in
            VenueSync(
                service: service,
                clock: dependencies.clock,
                scheduler: dependencies.scheduler,
                config: dependencies.venueConfig
            )
        }
        self.organizerKey = effective.organizerPublicKeyHex.flatMap { OrganizerPublicKey(hex: $0) }
        self.announcementJitter = dependencies.announcementJitter
        self.internetCadence = InternetPositionCadence(
            interval: effective.internetSendInterval,
            moveThresholdMeters: effective.internetMoveThresholdMeters
        )
        let mesh = MeshRelay(link: dependencies.link, clock: dependencies.clock, scheduler: dependencies.scheduler)
        self.mesh = mesh
        let radio = dependencies.ranging ?? makePrecisionRanging()
        self.ranging = radio
        self.dropSync = DropSyncHub(
            sender: mesh,
            clock: dependencies.clock,
            scheduler: dependencies.scheduler,
            organizerKey: effective.organizerPublicKeyHex.flatMap { OrganizerPublicKey(hex: $0) },
            store: dependencies.dropAccessStore,
            clockSyncEnabled: dependencies.dropClockSync
        )
        self.tickTimer = RepeatingTick(scheduler: dependencies.scheduler)

        let loaded = dependencies.store.load()
        let stored: PersistedState
        if case .found(let state) = loaded {
            stored = state
        } else {
            stored = PersistedState()
        }
        let restored = Self.restore(stored, nowMillis: Self.millis(dependencies.clock.now()))
        let table = restored.table
        let initialSelf = Self.selfState(fix: dependencies.location.lastFix, heading: nil)
        self.storeReadable = loaded != .unavailable
        self.persisted = restored.state
        self.group = restored.group
        self.friendTable = table
        self.bluetooth = Self.bluetoothStatus(dependencies.link.availability)
        self.locationPermission = Self.permission(dependencies.location.authorization)
        self.selfState = initialSelf

        self.friendsOut = Broadcaster(initial: table.states, replaysLatest: true, bufferSize: 1)
        self.meOut = Broadcaster(initial: initialSelf, replaysLatest: true, bufferSize: 1)
        self.eventsOut = Broadcaster(initial: nil, replaysLatest: false, bufferSize: Self.eventsBufferSize)
        self.statusOut = Broadcaster(initial: FriendFinderStatus(), replaysLatest: true, bufferSize: 1)
        self.diagnosticsOut = Broadcaster(initial: Diagnostics(), replaysLatest: true, bufferSize: 1)
        self.crowdOut = Broadcaster(initial: CrowdSnapshot.empty, replaysLatest: true, bufferSize: 1)
        self.announcementsOut = Broadcaster(initial: [], replaysLatest: true, bufferSize: 1)
        self.placesOut = Broadcaster(initial: PlacesSnapshot.empty, replaysLatest: true, bufferSize: 1)
        // `.some(nil)`: replay "no point" to the first reader, not "no value yet".
        self.meetingPointOut = Broadcaster(initial: .some(nil), replaysLatest: true, bufferSize: 1)
        self.seekingOut = Broadcaster(initial: .some(nil), replaysLatest: true, bufferSize: 1)
        self.incomingSeeksOut = Broadcaster(initial: [], replaysLatest: true, bufferSize: 1)
        self.precisionOut = Broadcaster(
            initial: Self.idlePrecisionState(supported: radio.capabilities.supportsDistance),
            replaysLatest: true,
            bufferSize: 1
        )

        mesh.setFrameHandler { [weak self] received in
            self?.hop { $0.handleMeshFrame(received) }
        }
        mesh.setNeighbourHandler { [weak self] change in
            self?.hop { $0.handleNeighbourChange(change) }
        }
        mesh.setAvailabilityHandler { [weak self] availability in
            self?.hop { $0.handleAvailability(availability) }
        }
        mesh.setDirectDuplicateHandler { [weak self] received in
            self?.hop { $0.handleDirectDuplicate(received) }
        }
        mesh.setSignalHandler { [weak self] link, rssi in
            self?.hop { $0.handleSignal(link: link, rssi: rssi) }
        }
        radio.setHandler { [weak self] event, generation in
            self?.hop { $0.handlePrecisionEvent(event, generation: generation) }
        }
        location.setEventHandler { [weak self] event in
            self?.hop { $0.handleLocationEvent(event) }
        }
        environment.addLifecycleObserver { [weak self] event in
            self?.hop { $0.handleLifecycle(event) }
        }
        environment.addProtectedDataObserver { [weak self] in
            self?.hop { $0.reloadStoreIfUnavailable(trigger: "protected data became available") }
        }
        courier?.setPacketHandler { [weak self] frame, source, receivedAt in
            self?.hop { $0.handleInternetFrame(frame, source: source, at: receivedAt) }
        }
        courier?.setStatusHandler { [weak self] _ in
            self?.hop { $0.handleInternetStatusChange() }
        }
        crowdReporter?.setSnapshotHandler { [weak self] snapshot in
            self?.hop { $0.crowdOut.update(snapshot) }
        }
        crowdReporter?.setFailureHandler { [weak self] line in
            self?.hop { $0.noteCrowdFailure(line) }
        }
        venueSync?.setPlacesHandler { [weak self] snapshot in
            self?.hop { $0.placesOut.update(snapshot) }
        }
        venueSync?.setAnnouncementPartsHandler { [weak self] parts in
            self?.hop { $0.handleVenueAnnouncements(parts) }
        }

        queue.sync {
            if !storeReadable {
                appendLog("stored state unavailable: no group and no saving until it can be read")
            }
            if effective.organizerPublicKeyHex != nil, organizerKey == nil {
                appendLog("organizer public key is not a valid key: announcements off")
            }
            restoreOrganizer()
            rebuildMeetingBoard()
            rebuildSeekBoard()
            rebuildPrecisionSession()
            courier?.setGroup(group?.cipher.tag)
            applyCrowdSharing()
            if shouldResumeAfterRelaunch {
                startTransports(logText: "restarted after relaunch")
            } else {
                armSharingFlipJob()
            }
            publishStatus()
            refreshDiagnostics()
        }
    }

    deinit {
        // No other reference exists, so the confined state is safe to read here.
        tickTimer.cancel()
        sharingFlipWork?.cancel()
        announcementRoundWork?.cancel()
        announcementExpiryWork?.cancel()
        headingPublishWork?.cancel()
        headingUnusableWork?.cancel()
        meetingExpiryWork?.cancel()
        meetingWakeWork?.cancel()
        seekExpiryWork?.cancel()
        for work in pendingSeekCopies.values { work.work.cancel() }
        for work in pendingMeetingCopies.values { work.cancel() }
        for work in pendingPingCopies.values { work.cancel() }
        for work in pendingAnnouncementCopies.values { work.cancel() }
        if isRunning {
            mesh.stop()
            location.stop()
            courier?.stop()
            crowdReporter?.stop()
            venueSync?.stop()
        }
        friendsOut.finish()
        meOut.finish()
        eventsOut.finish()
        statusOut.finish()
        diagnosticsOut.finish()
        crowdOut.finish()
        announcementsOut.finish()
        placesOut.finish()
        meetingPointOut.finish()
        seekingOut.finish()
        incomingSeeksOut.finish()
        precisionOut.finish()
        ranging.stop()
        pairingOut.finish()
    }

    // MARK: - FriendFinder

    /// Asks for location permission (without waiting for the answer), then starts location,
    /// the mesh and the send tick. Starting with no group is allowed: the phone only relays.
    /// When already running it only checks the permissions again, reports them through
    /// `status` and returns without throwing. Loads the store again first if it was unavailable.
    /// - Throws: when not running, `.locationUnauthorized` when location is already denied
    ///   or restricted, `.bluetoothUnauthorized` when the link layer already reports
    ///   `.unauthorized` (the real one knows only after the first prompt was answered).
    func start() async throws {
        try queue.sync { try startOnQueue() }
    }

    func stop() {
        queue.sync { stopOnQueue() }
    }

    func createGroup() -> GroupInvite {
        queue.sync {
            let key = GroupKey.generate()
            adopt(key: key, inviterName: persisted.displayName, logText: "group created")
            return GroupInvite(key: key, inviterName: persisted.displayName)
        }
    }

    /// Joins the invite's group. An invite for the group this phone is already in (the same
    /// QR code scanned again) changes nothing: the member ID and the friends are kept.
    func join(_ invite: GroupInvite) throws {
        guard let key = invite.key else { throw FriendFinderError.invalidInvite }
        queue.sync {
            if let group, group.key == key {
                appendLog("invite for the current group: member ID and friends kept")
                return
            }
            adopt(key: key, inviterName: invite.inviterName, logText: "group joined")
        }
    }

    /// Leaves the group. The only things that go out are the stops of a precision attempt and of a
    /// search in progress, one copy each, while the group key can still seal them: without them the
    /// friend would go on showing "te caută" and waiting for a measurement.
    func leaveGroup() {
        queue.sync {
            guard group != nil else { return }
            endAttemptsBeforeTheGroupGoes()
            group = nil
            friendTable = FriendTable()
            persisted.group = nil
            persisted.knownFriends = []
            save()
            groupDidChange()
            appendLog("group left")
            publishFriends()
            publishStatus()
        }
    }

    /// The current group's invite, carrying this phone's display name: whoever scans it
    /// joins from this phone.
    func currentInvite() -> GroupInvite? {
        queue.sync {
            group.map { GroupInvite(key: $0.key, inviterName: persisted.displayName) }
        }
    }

    /// Stores the name and, when running in a group, sends a profile at once (the regular
    /// profile cadence would carry it too, within `profileEveryNthPosition` ticks).
    func setDisplayName(_ name: String) {
        queue.sync {
            guard persisted.displayName != name else { return }
            persisted.displayName = name
            save()
            appendLog("display name changed")
            if isRunning, let profile = profilePacket(), let frame = seal(profile) {
                broadcast(frame, toInternet: true)
            }
            publishStatus()
        }
    }

    var friends: AsyncStream<[FriendState]> { friendsOut.stream() }

    var me: AsyncStream<SelfState> { meOut.stream() }

    /// Emits `pingReceived` for pings addressed to this phone and `announcementReceived` for
    /// each announcement completed here (see the type's documentation).
    var events: AsyncStream<FriendFinderEvent> { eventsOut.stream() }

    var status: AsyncStream<FriendFinderStatus> { statusOut.stream() }

    var diagnostics: AsyncStream<Diagnostics> { diagnosticsOut.stream() }

    /// `CrowdSnapshot.empty` until the reporter's first fetch, and again after `stop()`.
    var crowd: AsyncStream<CrowdSnapshot> { crowdOut.stream() }

    /// Stores the consent and applies it to the reporter (see the type's documentation).
    func setCrowdSharing(_ on: Bool) {
        queue.sync {
            guard persisted.crowdSharing != on else { return }
            persisted.crowdSharing = on
            save()
            appendLog(on ? "crowd sharing on" : "crowd sharing off")
            applyCrowdSharing()
            publishStatus()
            refreshDiagnostics()
        }
    }

    /// Sends a ping to `friend`: three copies 1.5 s apart, each a fresh frame, over
    /// Bluetooth and, with a courier, the internet. Returns once the first copy is handed
    /// over. Does nothing when not running, in no group, or for this phone's own ID. The
    /// later copies are dropped when the engine stops or the group changes first.
    func ping(_ friend: FriendID) async {
        queue.sync { pingOnQueue(friend) }
    }

    /// `setSharing(false, until: t)` pauses: positions go out marked paused, with no
    /// coordinate, and sharing resumes once the clock passes `t`. `setSharing(true, until: t)`
    /// shares and pauses once the clock passes `t`. `nil`: until changed. The flip is checked
    /// whenever a position is built and on every tick, and is persisted. When running in a
    /// group, a position goes out at once.
    func setSharing(_ on: Bool, until: Date?) {
        queue.sync {
            persisted.isSharing = on
            persisted.sharingFlipsAt = until
            armSharingFlipJob()
            switch (on, until) {
            case (true, nil): appendLog("sharing resumed")
            case (true, _): appendLog("sharing resumed with an end time")
            case (false, nil): appendLog("sharing paused")
            case (false, _): appendLog("sharing paused with a resume time")
            }
            save()
            if isRunning, group != nil {
                sendPosition(trigger: nil, withProfile: false)
            }
            publishStatus()
        }
    }

    // MARK: Announcements, places and organizer mode

    /// Complete, verified announcements valid now, newest first (see the type's documentation).
    /// Expired ones are dropped before the stream is made, so its first value is current.
    var announcements: AsyncStream<[Announcement]> {
        queue.sync { pruneAnnouncements() }
        return announcementsOut.stream()
    }

    /// The last places snapshot `VenueSync` fetched; `.empty` before the first and without a
    /// venue service. Kept after `stop()`.
    var places: AsyncStream<PlacesSnapshot> { placesOut.stream() }

    /// True when the public key derived from `code` is the configured organizer key: the code
    /// is then stored until `lockOrganizer()` (when the store cannot be read now, once it can,
    /// over whatever it holds). Never logs the code.
    func unlockOrganizer(code: String) -> Bool {
        queue.sync {
            guard let credentials = Self.organizerCredentials(code: code, matching: organizerKey) else {
                appendLog("organizer code refused")
                return false
            }
            organizer = credentials
            persisted.organizerCode = code
            noteOrganizerChoice()
            save()
            appendLog("organizer mode unlocked")
            publishStatus()
            return true
        }
    }

    /// Turns organizer mode off and erases the stored code: the only call that erases it. While
    /// the store cannot be read, the code stored there is erased once it can.
    func lockOrganizer() {
        queue.sync {
            guard organizer != nil || persisted.organizerCode != nil || !storeReadable else { return }
            organizer = nil
            persisted.organizerCode = nil
            noteOrganizerChoice()
            save()
            appendLog("organizer mode locked")
            publishStatus()
        }
    }

    /// Signs the announcement with a random ID, issued now; stores it (no event for it here);
    /// sends every part over Bluetooth at once and again after 2 s and 6 s (while running);
    /// and hands the parts to `VenueSync` for upload when there is a venue service.
    func sendAnnouncement(text: String, kind: AnnouncementKind, validMinutes: Int) async throws -> Announcement {
        try queue.sync { try sendAnnouncementOnQueue(text: text, kind: kind, validMinutes: validMinutes) }
    }

    /// Organizer only; the draft is validated before the venue service is needed.
    func savePlace(_ draft: PlaceDraft, id: String?) async throws -> String {
        let token = try organizerToken()
        let valid = try draft.validated()
        guard let venueSync else { throw VenueError.unavailable }
        return try await venueSync.savePlace(valid, id: id, organizerToken: token)
    }

    func deletePlace(id: String) async throws {
        let token = try organizerToken()
        guard let venueSync else { throw VenueError.unavailable }
        try await venueSync.deletePlace(id: id, organizerToken: token)
    }

    func venueStats() async throws -> VenueStats {
        let token = try organizerToken()
        guard let venueSync else { throw VenueError.unavailable }
        return try await venueSync.stats(organizerToken: token)
    }

    // MARK: Meeting point

    /// Sets the group's meeting point (see the type's documentation). Does nothing in no group
    /// or for a coordinate that is not finite or out of range. While stopped the point is held
    /// and shown, and goes out once neighbours are there.
    func setMeetingPoint(_ coordinate: Coordinate, label: String?) async {
        queue.sync { setMeetingPointOnQueue(coordinate, label: label) }
    }

    /// Clears the point for the whole group. Does nothing when there is none.
    func clearMeetingPoint() async {
        queue.sync { clearMeetingPointOnQueue() }
    }

    /// The shown point, `nil` when none. Replays the current value; the value is brought up to
    /// date (an expired point is gone) before the stream is made.
    var meetingPoint: AsyncStream<MeetingPoint?> {
        queue.sync { publishMeetingPoint() }
        return meetingPointOut.stream()
    }

    func currentMeetingPoint() async -> MeetingPoint? {
        queue.sync { meetingBoard?.current(now: clock.now()) }
    }

    // MARK: Seeking

    /// Starts looking for `friend` (see the type's documentation). Does nothing when not
    /// running, in no group, or for this phone's own ID. Replaces a search for another friend,
    /// who is told it stopped; for the same friend it changes nothing, unless that friend has
    /// reported "seen": then it is a new search.
    func startSeeking(_ friend: FriendID) async {
        queue.sync { startSeekingOnQueue(friend) }
    }

    /// Ends the search; the friend is told. Does nothing when none runs.
    func stopSeeking() async {
        queue.sync { stopSeekingOnQueue() }
    }

    /// This user saw the notice that `friend` is looking for them: marks it and sends "seen".
    /// Does nothing when `friend` is not looking for this user now. A second call for the same
    /// search sends nothing. While stopped the mark is kept and "seen" goes out in answer to the
    /// seeker's next refresh.
    func acknowledgeSeek(from friend: FriendID) async {
        queue.sync { acknowledgeSeekOnQueue(friend) }
    }

    /// The search this user started, `nil` when none. Replays the current value.
    var seeking: AsyncStream<SeekState?> {
        queue.sync { publishSeeking() }
        return seekingOut.stream()
    }

    /// Who is looking for this user now, newest first; an entry goes when the seeker stops or
    /// after 120 s without a refresh. Replays the current list, brought up to date first.
    var incomingSeeks: AsyncStream<[IncomingSeek]> {
        queue.sync { publishIncomingSeeks() }
        return incomingSeeksOut.stream()
    }

    // WIRING: pairing. Stubs with the behaviour of an engine that cannot pair: nothing starts, the
    // phase stays `.idle`, and `FriendFinderStatus.pairingAvailable` stays false. See
    // docs/NEXT_STEPS.md for what the real calls are.
    func startPairing(_ role: PairingRole) async {}

    func confirmPairingCode() async {}

    func rejectPairingCode() async {}

    func cancelPairing() async {}

    var pairing: AsyncStream<PairingPhase> { pairingOut.stream() }

    // MARK: Precision finding

    /// Starts ranging `friend` with UWB (see the type's documentation). Does nothing when not
    /// running, in no group, or for a member this phone has not heard. Replaces an attempt for
    /// another friend, who is told to stop. On a phone without UWB the state becomes
    /// `.unsupported`. Allowed while sharing is paused: the user asked for it.
    func startPrecisionFinding(_ friend: FriendID) async {
        queue.sync { startPrecisionOnQueue(friend) }
    }

    /// Ends the attempt; the friend is told. The state becomes idle.
    func stopPrecisionFinding() async {
        queue.sync { stopPrecisionOnQueue() }
    }

    /// The state of precision finding; replays the current one. `PrecisionState.idle` when
    /// nothing runs, `.unsupported` on a phone without UWB.
    var precision: AsyncStream<PrecisionState> {
        queue.sync { publishPrecision() }
        return precisionOut.stream()
    }

    /// `true` when this phone has the hardware for precise distance.
    var isPrecisionSupported: Bool { ranging.capabilities.supportsDistance }

    /// Brings up the system's Nearby Interaction question now, so that precision finding can
    /// start by itself later. Does nothing on a phone without UWB, and never sends anything.
    func requestPrecisionPermission() async {
        ranging.primePermission()
    }

    /// Does nothing: SOS is out of scope for the demo.
    func sendSOS() async {}

    // MARK: - Synchronous snapshots (tests)

    func currentFriends() -> [FriendState] {
        queue.sync { friendStates(now: clock.now()) }
    }

    func currentStatus() -> FriendFinderStatus {
        queue.sync { makeStatus() }
    }

    func currentSelf() -> SelfState {
        queue.sync { selfState }
    }

    /// How many values `me` has been given since init.
    func currentSelfPublishCount() -> Int {
        queue.sync { selfPublishCount }
    }

    /// How many values `friends` has been given since init.
    func currentFriendsPublishCount() -> Int {
        queue.sync { friendsPublishCount }
    }

    func currentDiagnostics() -> Diagnostics {
        queue.sync { diagnosticsValue }
    }

    func currentGroupCounters() -> GroupCounters {
        queue.sync { groupCounters }
    }

    /// The mesh session ID this engine sends with.
    var sessionID: SessionID { mesh.sessionID }

    /// Returns once the mesh and this engine have handled everything already queued.
    /// Must not be called from the engine's queue.
    func waitUntilIdle() {
        mesh.waitUntilIdle()
        queue.sync {}
    }

    /// Runs `ingest` with the current time, as if the frame had arrived over Bluetooth.
    func ingestForTesting(_ frame: MeshFrame, source: Source = .bluetooth) {
        queue.sync { ingest(frame, source: source, at: clock.now()) }
    }

    /// The internet courier's status; nil when there is no internet transport.
    func currentInternetStatus() -> InternetCourierStatus? {
        courier?.status()
    }

    /// Returns once the internet courier has no transport call running. Tests only.
    func waitUntilInternetIdle() async {
        await courier?.waitUntilIdle()
    }

    /// Returns once the crowd reporter has no service call running. Tests only.
    func waitUntilCrowdIdle() async {
        await crowdReporter?.waitUntilIdle()
    }

    /// The crowd reporter's counters; nil without a crowd service. Tests only.
    func currentCrowdCounters() -> CrowdReporterCounters? {
        crowdReporter?.counters()
    }

    /// Returns once the venue sync has no service call running. Tests only.
    func waitUntilVenueIdle() async {
        await venueSync?.waitUntilIdle()
    }

    /// The venue sync's counters; nil without a venue service.
    func currentVenueCounters() -> VenueSyncCounters? {
        venueSync?.counters()
    }

    /// The meeting point board's counters; nil in no group. Tests only.
    func currentMeetingPointCounters() -> MeetingPointBoard.Counters? {
        queue.sync { meetingBoard?.counters }
    }

    /// What became of the precision packets that reached the engine. Tests and diagnostics.
    func currentPrecisionCounters() -> PrecisionCounters {
        queue.sync { precisionCounters }
    }

    /// The seek board's counters; nil in no group. Tests only.
    func currentSeekCounters() -> SeekBoard.Counters? {
        queue.sync { seekBoard?.counters }
    }

    func currentAnnouncementCounters() -> AnnouncementCounters {
        queue.sync { announcementCounters }
    }

    func currentAnnouncements() -> [Announcement] {
        queue.sync {
            pruneAnnouncements()
            return publishedAnnouncements
        }
    }

    /// Runs one re-send round now, as the round timer would. Returns whether it sent anything.
    @discardableResult
    func runAnnouncementRoundForTesting() -> Bool {
        queue.sync { runAnnouncementRound() }
    }

    // MARK: - Start and stop (queue)

    private func startOnQueue() throws {
        reloadStoreIfUnavailable(trigger: "start")
        location.requestAuthorization()
        let authorization = location.authorization
        updateLocationPermission(Self.permission(authorization))
        let availability = link.availability
        updateBluetooth(Self.bluetoothStatus(availability))
        if isRunning {
            // Idempotent: the permissions were checked again above; status reports them.
            if !persisted.wasRunning {
                persisted.wasRunning = true
                save()
            }
            appendLog("start while running: permissions checked again")
            publishStatus()
            refreshDiagnostics()
            return
        }
        if authorization == .denied || authorization == .restricted {
            appendLog("start refused: location not authorized")
            publishStatus()
            throw FriendFinderError.locationUnauthorized
        }
        if availability == .unauthorized {
            appendLog("start refused: bluetooth not authorized")
            publishStatus()
            throw FriendFinderError.bluetoothUnauthorized
        }
        if !persisted.wasRunning {
            persisted.wasRunning = true
            save()
        }
        startTransports(logText: "started")
    }

    private func startTransports(logText: String) {
        guard !isRunning else { return }
        isRunning = true
        runGeneration &+= 1
        positionSends = 0
        // The start counts as a send: the first position goes out one interval later (the
        // `.ready` catch-up covers new neighbours before that).
        lastPositionSendAt = clock.now()
        internetCadence.reset()
        sharingFlipWork?.cancel()
        sharingFlipWork = nil
        courierReachableInRun = false
        lastHelloRepeatAt = clock.now()
        location.setHeadingActive(environment.isAppActive)
        location.start()
        mesh.start()
        dropSync.engineStarted()
        courier?.start()
        applyCrowdSharing()
        feedCrowdFix()
        crowdReporter?.start()
        venueSync?.start()
        updateBluetooth(Self.bluetoothStatus(link.availability))
        restartTimer()
        scheduleAnnouncementRound()
        appendLog(logText)
        applySharingFlipIfDue()
        publishProfileToInternet()
        pruneAnnouncements()
        publishStatus()
        refreshDiagnostics()
    }

    /// (Re)starts the send timer: it fires one interval from now, then every interval.
    private func restartTimer() {
        let generation = runGeneration
        tickTimer.start(interval: configuration.bluetoothSendInterval) { [weak self] in
            self?.hop { $0.tick(generation: generation) }
        }
    }

    private func stopOnQueue() {
        if persisted.wasRunning {
            persisted.wasRunning = false
            save()
        }
        guard isRunning else {
            publishStatus()
            return
        }
        isRunning = false
        runGeneration &+= 1
        tickTimer.cancel()
        endSeekingForStop()
        endPrecisionForStop()
        cancelPendingPingCopies()
        cancelPendingMeetingCopies()
        meetingWakeWork?.cancel()
        meetingWakeWork = nil
        meetingWakeGeneration &+= 1
        cancelAnnouncementSends()
        mesh.stop()
        dropSync.engineStopped()
        location.stop()
        courier?.stop()
        crowdReporter?.stop()
        venueSync?.stop()
        readyLinks.removeAll()
        resetProximity()
        // Heading updates stopped with location: a direction kept now would go stale.
        forgetHeading()
        applyHeadingTarget()
        nearbyPhoneCount = 0
        armSharingFlipJob()
        pruneAnnouncements()
        appendLog("stopped")
        publishStatus()
        refreshDiagnostics()
    }

    private func adopt(key: GroupKey, inviterName: String, logText: String) {
        endAttemptsBeforeTheGroupGoes()
        let memberID = FriendID.random()
        group = GroupContext(key: key, cipher: GroupCipher(key: key), memberID: memberID)
        friendTable = FriendTable()
        persisted.group = PersistedState.Group(key: key.rawValue, memberID: memberID.rawValue, inviterName: inviterName)
        persisted.knownFriends = []
        save()
        groupDidChange()
        appendLog(logText)
        publishFriends()
        publishStatus()
        if isRunning {
            // Neighbours already linked get no new catch-up: tell them about the new member now.
            sendPosition(trigger: nil, withProfile: true)
        }
    }

    /// The phone is about to leave this group (or join another one): the friend of a precision
    /// attempt and the friend being searched get their stop now, with the old group's key, one
    /// copy each over Bluetooth (a burst would not outlive the group). Nothing when stopped.
    private func endAttemptsBeforeTheGroupGoes() {
        guard isRunning, group != nil else { return }
        endSeekingForStop()
        endPrecisionForStop()
    }

    /// Tells the courier about the new group (or none) and forgets per-group state.
    private func groupDidChange() {
        courier?.setGroup(group?.cipher.tag)
        internetCadence.reset()
        resetProximity()
        cancelPendingPingCopies()
        lastPingEventAt.removeAll()
        rebuildMeetingBoard()
        rebuildSeekBoard()
        rebuildPrecisionSession()
    }

    // MARK: - Pings (queue)

    private func pingOnQueue(_ friend: FriendID) {
        guard isRunning, let group, friend != group.memberID else { return }
        guard sendPing(to: friend) else { return }
        appendLog("ping sent")
        let generation = runGeneration
        let memberID = group.memberID
        for copy in 1..<Self.pingCopies {
            nextPingCopyID &+= 1
            let id = nextPingCopyID
            pendingPingCopies[id] = scheduler.schedule(after: Double(copy) * Self.pingCopyInterval) { [weak self] in
                self?.hop { $0.sendPingCopy(id: id, to: friend, generation: generation, memberID: memberID) }
            }
        }
    }

    /// A later copy: sent only while the run and the group it was asked in still hold.
    private func sendPingCopy(id: UInt64, to friend: FriendID, generation: UInt64, memberID: FriendID) {
        guard pendingPingCopies.removeValue(forKey: id) != nil else { return }
        guard isRunning, generation == runGeneration, group?.memberID == memberID else { return }
        sendPing(to: friend)
    }

    /// Seals a fresh ping frame and sends it over Bluetooth and to the internet.
    @discardableResult
    private func sendPing(to friend: FriendID) -> Bool {
        guard let group, let frame = seal(.ping(PingPacket(from: group.memberID, to: friend))) else { return false }
        broadcast(frame, toInternet: true)
        return true
    }

    private func cancelPendingPingCopies() {
        for work in pendingPingCopies.values { work.cancel() }
        pendingPingCopies.removeAll()
    }

    /// Emits `pingReceived` unless one was emitted for `sender` less than
    /// `pingEventInterval` ago. The name is the sender's known one, or empty; `at` is when
    /// the sender sent it, never later than now.
    private func notePingReceived(from sender: FriendID, sentAt: Date, now: Date) {
        if let last = lastPingEventAt[sender] {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.pingEventInterval { return }
        }
        lastPingEventAt[sender] = now
        if lastPingEventAt.count > Self.pingSendersTracked {
            lastPingEventAt = lastPingEventAt.filter { _, at in
                let elapsed = now.timeIntervalSince(at)
                return elapsed >= 0 && elapsed < Self.pingEventInterval
            }
        }
        let name = friendTable.entries[sender]?.name ?? ""
        groupCounters.pingEvents += 1
        eventsOut.send(.pingReceived(from: sender, name: name, at: min(sentAt, now)))
        appendLog("ping received")
    }

    // MARK: - Meeting point (queue)

    private func setMeetingPointOnQueue(_ coordinate: Coordinate, label: String?) {
        guard let board = meetingBoard else { return }
        let outgoing = board.set(coordinate: coordinate, label: label, now: clock.now())
        guard !outgoing.packets.isEmpty else { return }
        appendLog("meeting point set")
        sendLocalMeetingAction(outgoing)
        afterMeetingBoardChange()
    }

    private func clearMeetingPointOnQueue() {
        guard let board = meetingBoard else { return }
        let outgoing = board.clear(now: clock.now())
        guard !outgoing.packets.isEmpty else { return }
        appendLog("meeting point cleared")
        sendLocalMeetingAction(outgoing)
        afterMeetingBoardChange()
    }

    /// The packet of a local set or clear goes out now and again after each of the burst's
    /// delays, a fresh frame each time. A newer local action drops the copies still waiting.
    private func sendLocalMeetingAction(_ outgoing: MeetingPointBoard.Outgoing) {
        cancelPendingMeetingCopies()
        guard isRunning, let group, let burst = outgoing.burst else { return }
        let generation = runGeneration
        let memberID = group.memberID
        for packet in outgoing.packets {
            sendMeetingPoint(packet)
            for delay in burst.copyDelays {
                nextMeetingCopyID &+= 1
                let id = nextMeetingCopyID
                pendingMeetingCopies[id] = scheduler.schedule(after: delay) { [weak self] in
                    self?.hop { $0.sendMeetingPointCopy(id: id, packet: packet, generation: generation, memberID: memberID) }
                }
            }
        }
    }

    /// A later copy: sent only while the run and the group it was set in still hold.
    private func sendMeetingPointCopy(id: UInt64, packet: MeetingPointPacket, generation: UInt64, memberID: FriendID) {
        guard pendingMeetingCopies.removeValue(forKey: id) != nil else { return }
        guard isRunning, generation == runGeneration, group?.memberID == memberID else { return }
        sendMeetingPoint(packet)
    }

    /// Seals a fresh frame around `packet` and sends it over Bluetooth and the internet.
    private func sendMeetingPoint(_ packet: MeetingPointPacket, toInternet: Bool = true) {
        guard let frame = seal(.meetingPoint(packet)) else { return }
        broadcast(frame, toInternet: toInternet)
    }

    /// Whether a round of resends should also go to the internet: not when a copy came from
    /// there less than `meetingInternetQuietTime` ago, because somebody else is refreshing it.
    private func meetingResendGoesToInternet(now: Date) -> Bool {
        guard let last = lastMeetingPointFromInternetAt else { return true }
        let elapsed = now.timeIntervalSince(last)
        return elapsed < 0 || elapsed >= Self.meetingInternetQuietTime
    }

    private func cancelPendingMeetingCopies() {
        for work in pendingMeetingCopies.values { work.cancel() }
        pendingMeetingCopies.removeAll()
    }

    /// A frame of type `0x14` that opened with this group's key. Only rule 5 applies (`sentAt`
    /// not ahead of the clock; rule 7 was checked on entry): rule 6 does not, because the
    /// frame's sender is not `setBy` and any member sends the record again, so the board's own
    /// ordering and duplicate handling take its place (WIRE_FORMAT §13). Never logs the point.
    private func handleMeetingPoint(_ packet: MeetingPointPacket, frame: MeshFrame, source: Source, now: Date) {
        guard frame.header.sentAtMillis <= Self.millis(now) &+ FriendTable.maxFutureSkewMillis else {
            groupCounters.fromTheFuture += 1
            return
        }
        guard let board = meetingBoard else { return }
        // `sender` is not used by the board, which trusts every member of the group alike. A copy
        // that did not come over Bluetooth tells nothing about the neighbours in range, so it
        // neither moves this phone's next send nor cancels one that was asked for.
        let overBluetooth = source == .bluetooth
        let outcome = board.handle(packet, sender: packet.setBy, now: now, hearingCountsAsSending: overBluetooth)
        if !overBluetooth {
            switch outcome {
            case .accepted, .duplicate: lastMeetingPointFromInternetAt = now
            case .stale, .rejected: break
            }
        }
        guard case .accepted = outcome else { return }
        groupCounters.meetingPoints += 1
        if !overBluetooth {
            // New to the neighbours in range, who cannot have it from the internet.
            noteMeetingMemberAppeared()
        }
        appendLog(packet.isCleared ? "meeting point cleared by a member" : "meeting point received")
        afterMeetingBoardChange()
    }

    /// After anything that may have changed the held record: keeps the stored copy and the
    /// published value in step with it.
    private func afterMeetingBoardChange() {
        persistMeetingPointIfChanged()
        publishMeetingPoint()
    }

    private func persistMeetingPointIfChanged() {
        guard persisted.group != nil, let board = meetingBoard else { return }
        let data = board.persisted
        guard data != persisted.group?.meetingPoint else { return }
        persisted.group?.meetingPoint = data
        save()
    }

    /// Gives `meetingPoint` the point as it is now (nil once expired) and arms the job that
    /// ends it at its expiry.
    private func publishMeetingPoint() {
        let current = meetingBoard?.current(now: clock.now())
        meetingPointOut.update(current)
        meetingExpiryWork?.cancel()
        meetingExpiryWork = nil
        meetingExpiryGeneration &+= 1
        guard let current else { return }
        let generation = meetingExpiryGeneration
        let delay = max(0, current.expiresAt.timeIntervalSince(clock.now()))
        meetingExpiryWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.meetingExpiryFired(generation: generation) }
        }
    }

    private func meetingExpiryFired(generation: UInt64) {
        guard generation == meetingExpiryGeneration else { return }
        meetingExpiryWork = nil
        if isRunning {
            meetingTick()
        } else {
            // When the scheduler ran ahead of the wall clock nothing expired yet: wait for the rest.
            publishMeetingPoint()
        }
    }

    /// Ticks the board, sends what it returns while running, and publishes an expiry.
    private func meetingTick() {
        guard let board = meetingBoard else { return }
        let now = clock.now()
        let packets = board.tick(now: now)
        if isRunning {
            let toInternet = meetingResendGoesToInternet(now: now)
            for packet in packets { sendMeetingPoint(packet, toInternet: toInternet) }
        }
        afterMeetingBoardChange()
    }

    /// A new member or a new link: the board sends the held record again after 1 to 3 s. The
    /// engine tick is coarser than that, so a job at the end of the range ticks the board.
    private func noteMeetingMemberAppeared() {
        guard isRunning, let board = meetingBoard, board.memberAppeared(now: clock.now()) else { return }
        meetingWakeWork?.cancel()
        meetingWakeGeneration &+= 1
        let generation = meetingWakeGeneration
        let run = runGeneration
        meetingWakeWork = scheduler.schedule(after: board.config.appearedDelay.upperBound + 0.05) { [weak self] in
            self?.hop { $0.meetingWakeFired(generation: generation, run: run) }
        }
    }

    private func meetingWakeFired(generation: UInt64, run: UInt64) {
        guard generation == meetingWakeGeneration, isRunning, run == runGeneration else { return }
        meetingWakeWork = nil
        meetingTick()
    }

    /// A board for the current group (none in no group), from the stored record. Drops the
    /// copies and wake-ups of the previous one and publishes the result.
    private func rebuildMeetingBoard() {
        cancelPendingMeetingCopies()
        meetingWakeWork?.cancel()
        meetingWakeWork = nil
        meetingWakeGeneration &+= 1
        lastMeetingPointFromInternetAt = nil
        if let group {
            meetingBoard = MeetingPointBoard(me: group.memberID, restoring: persisted.group?.meetingPoint)
        } else {
            meetingBoard = nil
        }
        publishMeetingPoint()
    }

    // MARK: - Precision finding (queue)

    private static func idlePrecisionState(supported: Bool) -> PrecisionState {
        supported ? .idle : PrecisionState(friend: nil, availability: .unsupported, reading: nil)
    }

    private func startPrecisionOnQueue(_ friend: FriendID) {
        guard isRunning, let session = precisionSession, friendTable.entries[friend] != nil else { return }
        syncPrecisionForeground(active: environment.isAppActive)
        appendLog("precision finding started")
        sendPrecision(session.start(friend: friend, now: clock.now()))
        publishPrecision()
    }

    private func stopPrecisionOnQueue() {
        guard let session = precisionSession else { return }
        let wasActive = session.activeFriend != nil
        sendPrecision(session.stop(now: clock.now()))
        if wasActive { appendLog("precision finding stopped") }
        publishPrecision()
    }

    /// The engine stops: the attempt ends, and the friend gets its stop while the mesh is up.
    private func endPrecisionForStop() {
        guard let session = precisionSession else { return }
        sendPrecision(session.stop(now: clock.now()))
        publishPrecision()
    }

    /// Seals each packet as a frame of its own and hands it to Bluetooth, never to the internet.
    private func sendPrecision(_ packets: [PrecisionPacket]) {
        for packet in packets {
            guard let frame = seal(.precision(packet)) else { continue }
            mesh.send(frame, to: .all)
            precisionCounters.sent += 1
        }
    }

    private func publishPrecision() {
        precisionOut.update(precisionSession?.state ?? Self.idlePrecisionState(supported: ranging.capabilities.supportsDistance))
    }

    private func precisionTick() {
        guard let session = precisionSession else { return }
        syncPrecisionForeground(active: environment.isAppActive)
        sendPrecision(session.tick(now: clock.now()))
        publishPrecision()
    }

    /// Tells the session whether the app is in the foreground, when that changed.
    private func syncPrecisionForeground(active: Bool) {
        guard let session = precisionSession, active != precisionSessionActive else { return }
        precisionSessionActive = active
        let now = clock.now()
        sendPrecision(active ? session.appDidBecomeActive(now: now) : session.appDidEnterBackground(now: now))
        publishPrecision()
    }

    private func handlePrecisionEvent(_ event: PrecisionRangingEvent, generation: UInt64) {
        guard let session = precisionSession else { return }
        sendPrecision(session.handle(event, generation: generation, now: clock.now()))
        publishPrecision()
    }

    /// A frame of type `0x13` that opened with this group's key. Only Bluetooth carries them, and
    /// only for this phone, from a member it has heard, not older than `maxPrecisionAge`, at a
    /// bounded rate; everything else is dropped and counted. Rule 6 does not apply: the session
    /// tells copies and late parts apart by their nonce.
    private func handlePrecisionPacket(_ packet: PrecisionPacket, frame: MeshFrame, source: Source, now: Date) {
        guard source == .bluetooth else {
            precisionCounters.notFromBluetooth += 1
            return
        }
        guard frame.header.sentAtMillis <= Self.millis(now) &+ FriendTable.maxFutureSkewMillis else {
            groupCounters.fromTheFuture += 1
            return
        }
        guard now.timeIntervalSince(frame.header.sentAt) <= Self.maxPrecisionAge else {
            precisionCounters.tooOld += 1
            return
        }
        guard let session = precisionSession, let group else { return }
        guard packet.to == group.memberID, packet.from != group.memberID else {
            precisionCounters.forOthers += 1
            return
        }
        guard friendTable.entries[packet.from] != nil else {
            precisionCounters.notAFriend += 1
            return
        }
        guard precisionRateAllows(packet, now: now) else {
            precisionCounters.rateLimited += 1
            return
        }
        syncPrecisionForeground(active: environment.isAppActive)
        if packet.kind == .offer, !effectiveSharing(now: now).isSharing {
            // The user paused sharing: ranging would tell the friend how far away this phone is.
            precisionCounters.declinedWhilePaused += 1
            if packet.partIndex == 0 {
                sendPrecision([.control(
                    from: group.memberID, to: packet.from, kind: .decline, reason: .busy, sessionNonce: packet.sessionNonce
                )])
            }
            return
        }
        precisionCounters.handed += 1
        sendPrecision(session.handle(packet, from: packet.from, now: now))
        publishPrecision()
    }

    /// At most `precisionPacketsPerWindow` packets per member per `precisionWindow`, and a new
    /// offer (another nonce than the member's last) at most every `precisionOfferSpacing`.
    private func precisionRateAllows(_ packet: PrecisionPacket, now: Date) -> Bool {
        var window = precisionInbound[packet.from] ?? PrecisionInboundWindow(start: now, count: 0)
        let elapsed = now.timeIntervalSince(window.start)
        if elapsed < 0 || elapsed >= Self.precisionWindow {
            window = PrecisionInboundWindow(start: now, count: 0)
        }
        guard window.count < Self.precisionPacketsPerWindow else { return false }
        if packet.kind == .offer {
            if let last = lastPrecisionOffer[packet.from], last.nonce != packet.sessionNonce {
                let since = now.timeIntervalSince(last.at)
                if since >= 0, since < Self.precisionOfferSpacing { return false }
            }
            if lastPrecisionOffer[packet.from]?.nonce != packet.sessionNonce {
                lastPrecisionOffer[packet.from] = (packet.sessionNonce, now)
            }
        }
        window.count += 1
        precisionInbound[packet.from] = window
        if precisionInbound.count > 2 * FriendTable.capacity {
            precisionInbound = precisionInbound.filter { now.timeIntervalSince($0.value.start) < Self.precisionWindow }
        }
        if lastPrecisionOffer.count > 2 * FriendTable.capacity {
            lastPrecisionOffer = lastPrecisionOffer.filter { now.timeIntervalSince($0.value.at) < Self.precisionWindow }
        }
        return true
    }

    /// A session for the current group (none in no group), idle. The previous one is stopped, which
    /// stops the radio; its stop packet has nowhere to go, the group being gone.
    private func rebuildPrecisionSession() {
        _ = precisionSession?.stop(now: clock.now())
        precisionInbound.removeAll()
        lastPrecisionOffer.removeAll()
        precisionSessionActive = true
        precisionSession = group.map { PrecisionSession(me: $0.memberID, ranging: ranging) }
        syncPrecisionForeground(active: environment.isAppActive)
        publishPrecision()
    }

    // MARK: - Seeking (queue)

    private func startSeekingOnQueue(_ friend: FriendID) {
        guard isRunning, let group, let board = seekBoard, friend != group.memberID else { return }
        let update = board.startSeeking(friend, now: clock.now())
        guard !update.outgoing.isEmpty else { return }
        cancelPendingSeekCopies(ofKind: .seeking)
        appendLog("seeking started")
        applySeekUpdate(update)
    }

    private func stopSeekingOnQueue() {
        guard let board = seekBoard else { return }
        let update = board.stopSeeking(now: clock.now())
        guard !update.outgoing.isEmpty else { return }
        cancelPendingSeekCopies(ofKind: .seeking)
        appendLog("seeking stopped")
        applySeekUpdate(update)
    }

    private func acknowledgeSeekOnQueue(_ friend: FriendID) {
        guard let board = seekBoard else { return }
        let update = board.acknowledge(from: friend, now: clock.now())
        guard !update.outgoing.isEmpty else { return }
        appendLog("seek acknowledged")
        applySeekUpdate(update)
    }

    /// A packet of a seek frame that opened with this group's key and is for this phone.
    private func noteSeekReceived(_ packet: SeekPacket, now: Date) {
        guard let board = seekBoard else { return }
        applySeekUpdate(board.handle(packet, now: now))
    }

    /// Sends what the board asks, emits its events and publishes what changed.
    private func applySeekUpdate(_ update: SeekBoard.Update) {
        sendSeek(update.outgoing)
        for event in update.events {
            switch event {
            case .received(let friend):
                eventsOut.send(.seekReceived(from: friend))
                appendLog("seek received")
            case .seen(let friend):
                eventsOut.send(.seekSeen(by: friend))
                appendLog("seek seen")
            }
        }
        publishSeeking()
        publishIncomingSeeks()
    }

    /// Each packet of `outgoing` now, and again after each of the burst's delays, a fresh frame
    /// each time. Nothing while stopped or in no group (the state was changed all the same).
    private func sendSeek(_ outgoing: SeekBoard.Outgoing) {
        guard isRunning, let group, !outgoing.packets.isEmpty else { return }
        let generation = runGeneration
        let memberID = group.memberID
        for packet in outgoing.packets {
            sealAndSendSeek(packet)
            for delay in outgoing.burst?.copyDelays ?? [] {
                nextSeekCopyID &+= 1
                let id = nextSeekCopyID
                let work = scheduler.schedule(after: delay) { [weak self] in
                    self?.hop { $0.sendSeekCopy(id: id, packet: packet, generation: generation, memberID: memberID) }
                }
                pendingSeekCopies[id] = PendingSeekCopy(work: work, kind: packet.kind)
            }
        }
    }

    private func sendSeekCopy(id: UInt64, packet: SeekPacket, generation: UInt64, memberID: FriendID) {
        guard pendingSeekCopies.removeValue(forKey: id) != nil else { return }
        guard isRunning, generation == runGeneration, group?.memberID == memberID else { return }
        sealAndSendSeek(packet)
    }

    private func sealAndSendSeek(_ packet: SeekPacket) {
        guard let frame = seal(.seek(packet)) else { return }
        broadcast(frame, toInternet: true)
    }

    private func cancelPendingSeekCopies(ofKind kind: SeekPacket.Kind? = nil) {
        for (id, pending) in pendingSeekCopies where kind == nil || pending.kind == kind {
            pending.work.cancel()
            pendingSeekCopies[id] = nil
        }
    }

    private func publishSeeking() {
        seekingOut.update(seekBoard?.seekState)
    }

    /// Gives `incomingSeeks` the list as it is now and arms the job at the next expiry.
    private func publishIncomingSeeks() {
        let now = clock.now()
        incomingSeeksOut.update(seekBoard?.incoming(now: now) ?? [])
        seekExpiryWork?.cancel()
        seekExpiryWork = nil
        seekExpiryGeneration &+= 1
        guard let next = seekBoard?.nextIncomingExpiry(now: now) else { return }
        let generation = seekExpiryGeneration
        let delay = max(0, next.timeIntervalSince(now))
        seekExpiryWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.seekExpiryFired(generation: generation) }
        }
    }

    private func seekExpiryFired(generation: UInt64) {
        guard generation == seekExpiryGeneration else { return }
        seekExpiryWork = nil
        // When the scheduler ran ahead of the wall clock nothing expired yet: wait for the rest.
        publishIncomingSeeks()
    }

    private func seekTick() {
        guard let board = seekBoard else { return }
        applySeekUpdate(board.tick(now: clock.now()))
    }

    /// The engine stops: the search ends, and the friend gets one "stopped" copy while the mesh
    /// is still up (a burst would not outlive the stop).
    private func endSeekingForStop() {
        cancelPendingSeekCopies()
        guard let board = seekBoard else { return }
        let update = board.stopSeeking(now: clock.now())
        guard !update.outgoing.isEmpty else { return }
        for packet in update.outgoing.packets { sealAndSendSeek(packet) }
        appendLog("seeking stopped")
        publishSeeking()
    }

    /// A board for the current group (none in no group), empty. Drops the copies of the previous one.
    private func rebuildSeekBoard() {
        cancelPendingSeekCopies()
        seekBoard = group.map { SeekBoard(me: $0.memberID) }
        publishSeeking()
        publishIncomingSeeks()
    }

    // MARK: - Sending (queue)

    private func tick(generation: UInt64) {
        guard isRunning, generation == runGeneration else { return }
        reloadStoreIfUnavailable(trigger: "tick", logsWhenStillUnavailable: false)
        applySharingFlipIfDue()
        sendPositionIfDue(.timer)
        nearbyPhoneCount = mesh.recentSenderCount()
        if crowdHasFix, usableFix() == nil {
            // The fix went stale (or location was refused without an event): stop reporting it.
            feedCrowdFix()
        }
        removeSilentFriends()
        proximityTick(now: clock.now())
        meetingTick()
        seekTick()
        precisionTick()
        reportDecryptFailuresIfDue(now: clock.now(), force: false)
        repeatHelloIfDue()
        pruneAnnouncements()
        publishStatus()
        refreshDiagnostics()
    }

    /// In no group this phone sends nothing but `hello`, once per link: repeat it so the
    /// neighbours' `nearbyPhoneCount` keeps counting this phone. A clock that went back
    /// repeats at once.
    private func repeatHelloIfDue() {
        guard group == nil else { return }
        let now = clock.now()
        if let last = lastHelloRepeatAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.helloRepeatInterval { return }
        }
        lastHelloRepeatAt = now
        mesh.repeatHello()
    }

    /// Publishes this phone's profile to the internet now, so friends reached only over the
    /// internet learn the name before the `profileEveryNthPosition`th position. Bluetooth
    /// needs no such help: every new link gets a profile. Nothing without a courier, in no
    /// group or when stopped.
    private func publishProfileToInternet() {
        guard isRunning, let courier, let profile = profilePacket(), let frame = seal(profile) else { return }
        courier.publishOwn(frame)
    }

    /// The one place that decides whether a position is due: running in a group, and the
    /// last position went out at least one interval ago (the timer gets a little slack, see
    /// `timerSlackFraction`). A wall clock that stepped back makes a send due.
    /// Returns whether a position was sent.
    @discardableResult
    private func sendPositionIfDue(_ trigger: SendTrigger) -> Bool {
        guard isRunning, group != nil else { return false }
        if let last = lastPositionSendAt {
            let elapsed = clock.now().timeIntervalSince(last)
            let interval = configuration.bluetoothSendInterval
            let slack = trigger == .timer ? interval * Self.timerSlackFraction : 0
            if elapsed >= 0, elapsed < interval - slack { return false }
        }
        sendPosition(trigger: trigger, withProfile: false)
        return true
    }

    /// A fix arrived between Bluetooth sends: when it moved at least the threshold from the
    /// last published fix (`InternetPositionCadence.isMove`), it goes to the internet now,
    /// alone; Bluetooth gets it at its own next send. Anything else waits for that send.
    private func publishMoveToInternetIfDue() {
        guard isRunning, group != nil, let courier, let position = positionPacket() else { return }
        let now = clock.now()
        guard internetCadence.isMove(position.state),
              let frame = seal(.position(position)) else { return }
        if courier.publishOwn(frame) {
            internetCadence.recordPublished(position.state, at: now)
        }
    }

    /// Broadcasts a position now and records the send. Every Nth position also carries a
    /// profile (`withProfile` forces one). A send not made by the timer (`trigger` other
    /// than `.timer`; nil for a state change) restarts the timer, so the next timer send
    /// comes one full interval later.
    ///
    /// The position also goes to the internet when `internetCadence` says so; a profile
    /// always does. The cadence counts a position as published only when the courier took
    /// it, so a refused one (unreachable, too many in flight) is offered again next time.
    private func sendPosition(trigger: SendTrigger?, withProfile: Bool) {
        guard let position = positionPacket(), let frame = seal(.position(position)) else { return }
        let now = clock.now()
        let toInternet = courier != nil && internetCadence.shouldPublish(position.state, now: now)
        if broadcast(frame, toInternet: toInternet) {
            internetCadence.recordPublished(position.state, at: now)
        }
        lastPositionSendAt = now
        positionSends += 1
        if withProfile || positionSends % configuration.profileEveryNthPosition == 0,
           let profile = profilePacket(), let frame = seal(profile) {
            broadcast(frame, toInternet: true)
        }
        if trigger != .timer {
            restartTimer()
        }
    }

    /// Every outgoing group frame for all neighbours goes through here: always over
    /// Bluetooth, and to the internet too when `toInternet` is set and there is a courier.
    /// Returns whether the courier took the frame.
    @discardableResult
    private func broadcast(_ frame: MeshFrame, toInternet: Bool) -> Bool {
        mesh.send(frame, to: .all)
        guard toInternet, let courier else { return false }
        return courier.publishOwn(frame)
    }

    /// A frame for one direct neighbour only (the catch-up after `hello`).
    private func send(_ frame: MeshFrame, toOnly linkID: LinkID) {
        mesh.send(frame, to: .only(linkID))
    }

    /// Seals one of this phone's packets into a frame. Pure apart from the header,
    /// which comes from the mesh; nil when in no group or on an encoding error.
    private func seal(_ packet: GroupPacket) -> MeshFrame? {
        guard let group else { return nil }
        do {
            let plaintext = try packet.encoded()
            let header = mesh.makeHeader(
                type: packet.frameType,
                payloadLength: PacketSealer.payloadLength(plaintextCount: plaintext.count),
                ttl: packet.frameType == .precision ? Self.precisionTTL : nil
            )
            return try PacketSealer.seal(plaintext, header: header, cipher: group.cipher)
        } catch {
            Log.engine.error("could not seal a packet of type \(packet.frameType.rawValue, privacy: .public)")
            return nil
        }
    }

    private func positionPacket() -> PositionPacket? {
        guard let group else { return nil }
        let battery = environment.batteryPercent()
        var packet = PositionPacket(memberID: group.memberID, state: currentPositionState(), battery: battery)
        if (try? packet.encoded()) == nil {
            // A fix the wire format cannot carry (out of range): send "no fix" instead.
            packet.state = .noFix
        }
        return packet
    }

    private func profilePacket() -> GroupPacket? {
        guard let group else { return nil }
        return .profile(ProfilePacket(memberID: group.memberID, name: persisted.displayName))
    }

    private func currentPositionState() -> PositionPacket.State {
        applySharingFlipIfDue()
        guard persisted.isSharing else { return .paused }
        // A borrowed position goes out as an ordinary fix with the larger accuracy: WIRE_FORMAT
        // section 5 has no flag for it (docs/WIRE_FORMAT.md, section 17).
        if let borrowed = currentBorrow(now: clock.now(), ownFix: location.lastFix) {
            return .fix(PositionPacket.Fix(
                time: borrowed.fixTime,
                coordinate: borrowed.coordinate,
                accuracyMeters: Self.wireAccuracy(borrowed.accuracyMeters)
            ))
        }
        guard let fix = usableFix() else { return .noFix }
        return .fix(PositionPacket.Fix(
            time: fix.timestamp,
            coordinate: fix.coordinate,
            accuracyMeters: Self.wireAccuracy(fix.accuracyMeters)
        ))
    }

    /// The fix a position may carry: none while location is denied or restricted (the
    /// fix from before the refusal must not go out), and none older than `maxFixAge`.
    private func usableFix() -> LocationFix? {
        let authorization = location.authorization
        guard authorization != .denied, authorization != .restricted, let fix = location.lastFix else { return nil }
        guard clock.now().timeIntervalSince(fix.timestamp) <= Self.maxFixAge else { return nil }
        return fix
    }

    /// Flips `isSharing` once the clock passes `sharingFlipsAt`, in either direction.
    private func applySharingFlipIfDue() {
        guard let flipsAt = persisted.sharingFlipsAt, clock.now() >= flipsAt else { return }
        persisted.isSharing.toggle()
        persisted.sharingFlipsAt = nil
        save()
        appendLog(persisted.isSharing ? "sharing resumed (pause ended)" : "sharing paused (share time ended)")
        publishStatus()
    }

    /// Removes the friends not heard from for an hour and keeps the stored list in step.
    private func removeSilentFriends() {
        let removed = friendTable.removeSilentMembers(nowMillis: Self.millis(clock.now()))
        guard removed > 0 else { return }
        appendLog("members not heard from for an hour removed: \(removed)")
        persistKnownFriendsIfChanged()
        publishFriends()
    }

    private func persistKnownFriendsIfChanged() {
        let known = friendTable.knownFriends
        guard known != persisted.knownFriends else { return }
        persisted.knownFriends = known
        save()
    }

    // MARK: - Receiving (queue)

    /// A frame the mesh heard over Bluetooth (any group, ours or not): offered to the
    /// bridge, then ingested. An announcement frame goes to the announcement path instead,
    /// and is never offered to the bridge.
    private func handleMeshFrame(_ received: ReceivedFrame) {
        lastBluetoothFrameAt = received.receivedAt
        if received.frame.header.type == .announcement {
            acceptAnnouncementPart(received.frame.payload, now: received.receivedAt)
            return
        }
        // Drop Sync frames have no group and are never bridged to the internet.
        if received.frame.header.type.isDropSync {
            dropSync.receive(received.frame, at: received.receivedAt, link: received.link)
            return
        }
        if received.frame.header.type.travelsOverInternet {
            courier?.offerForBridge(received.frame)
        }
        // Zero hops: the frame still has the ttl it was sent with, so the link it came on
        // is the sender's own (an unauthenticated ttl: see `DirectLinkMap` for the trust).
        let directLink = received.frame.header.ttl == mesh.originTTL ? received.link : nil
        ingest(received.frame, source: .bluetooth, at: received.receivedAt, directLink: directLink)
    }

    /// A frame the courier fetched (`source` is `.internet` or `.bridge`). Only ingested:
    /// never sent over Bluetooth, never offered to the bridge.
    private func handleInternetFrame(_ frame: MeshFrame, source: Source, at receivedAt: Date) {
        guard isRunning else { return }
        ingest(frame, source: source, at: receivedAt)
    }

    /// Every incoming group frame goes through here, whatever carried it. Applies the
    /// group-level acceptance rules (WIRE_FORMAT §6 rules 5 and 6, and rule 7 for frames
    /// that did not come over Bluetooth); an accepted frame may also trigger a due position
    /// send. Call on the engine queue.
    ///
    /// `directLink` is the link the frame arrived on when it arrived with zero hops, else nil.
    func ingest(_ frame: MeshFrame, source: Source, at now: Date, directLink: LinkID? = nil) {
        dispatchPrecondition(condition: .onQueue(queue))
        if source != .bluetooth, now.timeIntervalSince(frame.header.sentAt) > Self.maxInternetPacketAge {
            groupCounters.tooOld += 1
            return
        }
        guard let group else {
            groupCounters.otherGroup += 1
            return
        }
        switch PacketSealer.open(frame, cipher: group.cipher) {
        case .notOurGroup:
            groupCounters.otherGroup += 1
        case .authenticationFailed:
            groupCounters.decryptFailures += 1
            unreportedDecryptFailures += 1
            reportDecryptFailuresIfDue(now: now, force: false)
        case .malformed:
            groupCounters.malformed += 1
        case .packet(.precision(let part)):
            handlePrecisionPacket(part, frame: frame, source: source, now: now)
        case .packet(.meetingPoint(let point)):
            handleMeetingPoint(point, frame: frame, source: source, now: now)
        case .packet(let packet):
            if let directLink {
                noteDirectSighting(packet, on: directLink, now: now)
            }
            if case .ping(let ping) = packet, ping.to != group.memberID, ping.from != group.memberID {
                groupCounters.pingsForOthers += 1
                return
            }
            if case .seek(let seek) = packet {
                if seek.to != group.memberID, seek.from != group.memberID {
                    groupCounters.seeksForOthers += 1
                    return
                }
                if seek.kind == .seeking, now.timeIntervalSince(frame.header.sentAt) > Self.maxSeekAge {
                    // Held somewhere (a server, a relay) and delivered late: no longer a search.
                    groupCounters.staleSeeks += 1
                    return
                }
            }
            if case .ping = packet, now.timeIntervalSince(frame.header.sentAt) > Self.maxPingAge {
                // Held somewhere (a server, a relay) and delivered late: no longer a call.
                groupCounters.stalePings += 1
                return
            }
            let result = friendTable.accept(
                packet,
                sentAtMillis: frame.header.sentAtMillis,
                source: source,
                myID: group.memberID,
                nowMillis: Self.millis(now)
            )
            switch result {
            case .failure(.ownPacket):
                groupCounters.ownPackets += 1
            case .failure(.replayed):
                groupCounters.replayed += 1
            case .failure(.fromTheFuture):
                groupCounters.fromTheFuture += 1
            case .success(let accepted) where accepted.onlySourceUpgraded:
                groupCounters.sourceUpgrades += 1
                publishFriends()
            case .success(let accepted):
                groupCounters.accepted += 1
                if accepted.isFirstFromMember {
                    appendLog("first packet from a group member")
                    noteMeetingMemberAppeared()
                }
                if case .ping(let ping) = packet {
                    notePingReceived(from: ping.from, sentAt: frame.header.sentAt, now: now)
                }
                if case .seek(let seek) = packet {
                    noteSeekReceived(seek, now: now)
                }
                // A new name, or a member evicted by the size cap.
                persistKnownFriendsIfChanged()
                publishFriends()
                if case .position = packet {
                    // The friend may be the one this phone borrows from, or could become it.
                    reevaluateBorrowing(now: now)
                }
                if source != .bluetooth, friendTable.entries[packet.memberID]?.name.isEmpty == true {
                    publishProfileForUnknownMemberIfDue(now: now)
                }
                sendPositionIfDue(.groupFrame)
            }
        }
    }

    /// A member heard over the internet whose name this phone does not know probably does
    /// not know this phone's either (it joined, or just came online): publish the profile,
    /// at most once per `unknownMemberProfileInterval`.
    private func publishProfileForUnknownMemberIfDue(now: Date) {
        guard isRunning else { return }
        if let last = lastUnknownMemberProfileAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.unknownMemberProfileInterval { return }
        }
        lastUnknownMemberProfileAt = now
        publishProfileToInternet()
    }

    private func reportDecryptFailuresIfDue(now: Date, force: Bool) {
        guard unreportedDecryptFailures > 0 else { return }
        if !force, let last = lastDecryptFailureReport,
           now.timeIntervalSince(last) < Self.decryptFailureLogInterval {
            return
        }
        appendLog("frames with our group tag failed to decrypt: \(unreportedDecryptFailures)")
        unreportedDecryptFailures = 0
        lastDecryptFailureReport = now
    }

    // MARK: - Bluetooth proximity and borrowed position (queue)

    /// What the friends stream shows of the proximity data: the key of each friend's
    /// proximity, and which friends are heard directly.
    private struct ProximitySignature: Equatable {
        var keys: [FriendID: ProximityBook.Key] = [:]
        var direct: Set<FriendID> = []
    }

    private func proximitySignature(now: Date) -> ProximitySignature {
        ProximitySignature(
            keys: proximityBook.proximities(now: now).mapValues(ProximityBook.Key.init),
            direct: Set(friendTable.entries.keys.filter { proximityBook.isHeardDirectly($0, now: now) })
        )
    }

    /// The friend table's states with the proximity data added.
    private func friendStates(now: Date) -> [FriendState] {
        let proximities = proximityBook.proximities(now: now)
        return friendTable.states.map { state in
            state.with(
                proximity: proximities[state.id],
                isHeardDirectly: proximityBook.isHeardDirectly(state.id, now: now)
            )
        }
    }

    /// A group frame of `packet`'s sender arrived on `link` with zero hops (first copy or a
    /// duplicate over another link). Only the packets the sender itself originates count: a
    /// meeting point can be sent again by anyone, and a precision frame starts with a smaller ttl.
    private func noteDirectSighting(_ packet: GroupPacket, on link: LinkID, now: Date) {
        guard let group, packet.memberID != group.memberID else { return }
        switch packet {
        case .position, .profile, .ping, .seek:
            proximityBook.noteDirect(friend: packet.memberID, on: link, at: now)
            proximityDidChange(now: now)
        case .meetingPoint, .precision:
            return
        }
    }

    /// A frame already seen came again with zero hops, on another link (a friend reached over
    /// both Bluetooth roles): the second link may be the one whose signal this phone reads.
    private func handleDirectDuplicate(_ received: ReceivedFrame) {
        guard isRunning, let group else { return }
        guard case .packet(let packet) = PacketSealer.open(received.frame, cipher: group.cipher) else { return }
        noteDirectSighting(packet, on: received.link, now: clock.now())
    }

    /// A signal strength reading of an open link, taken just now.
    private func handleSignal(link: LinkID, rssi: Int) {
        guard isRunning else { return }
        let now = clock.now()
        proximityBook.addReading(rssi: rssi, on: link, at: now)
        proximityDidChange(now: now)
    }

    /// A link went away: its mapping and readings go with it.
    private func forgetProximity(ofLink link: LinkID) {
        proximityBook.linkClosed(link)
        proximityDidChange(now: clock.now())
    }

    /// Everything that depends on the proximity data: which links to read often, the borrowed
    /// position and what the friends stream shows.
    private func proximityDidChange(now: Date) {
        let priority = proximityBook.priorityLinks(now: now)
        if priority != signalPriorityLinks {
            signalPriorityLinks = priority
            mesh.setSignalPriority(priority)
        }
        reevaluateBorrowing(now: now)
        publishProximityWhenAllowed(now: now)
    }

    /// Publishes friends now when the proximity data changed and the stream last carried a
    /// proximity change at least `proximityPublishInterval` ago (or the clock went back);
    /// otherwise once that much time has passed. One waiting publish at most.
    private func publishProximityWhenAllowed(now: Date) {
        guard proximitySignature(now: now) != publishedProximity else {
            proximityPublishWork?.cancel()
            proximityPublishWork = nil
            return
        }
        if let last = lastProximityPublishAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.proximityPublishInterval {
                guard proximityPublishWork == nil else { return }
                let generation = proximityPublishGeneration
                proximityPublishWork = scheduler.schedule(after: Self.proximityPublishInterval - elapsed) { [weak self] in
                    self?.hop { $0.proximityPublishFired(generation: generation) }
                }
                return
            }
        }
        publishProximityNow(now: now)
    }

    private func proximityPublishFired(generation: UInt64) {
        guard generation == proximityPublishGeneration else { return }
        proximityPublishWork = nil
        let now = clock.now()
        if proximitySignature(now: now) != publishedProximity {
            publishProximityNow(now: now)
        }
    }

    private func publishProximityNow(now: Date) {
        proximityPublishWork?.cancel()
        proximityPublishWork = nil
        lastProximityPublishAt = now
        publishFriends()
    }

    private func cancelProximityPublish() {
        proximityPublishWork?.cancel()
        proximityPublishWork = nil
        proximityPublishGeneration &+= 1
    }

    /// Forgets all proximity data (stop, a new group).
    private func resetProximity() {
        proximityBook.removeAll()
        cancelProximityPublish()
        lastProximityPublishAt = nil
        if !signalPriorityLinks.isEmpty {
            signalPriorityLinks = []
            mesh.setSignalPriority([])
        }
        if borrowedPosition != nil {
            borrowedPosition = nil
            applyHeadingTarget()
        }
        publishedProximity = ProximitySignature()
    }

    /// The tick: forget what went stale, and let the stream and the borrowing follow.
    private func proximityTick(now: Date) {
        proximityBook.prune(now: now)
        proximityDidChange(now: now)
    }

    // MARK: Borrowed position

    /// The position to borrow now, or nil. Never while stopped, in no group, or with
    /// location refused or not decided (the user did not agree to a position being used).
    private func currentBorrow(now: Date, ownFix: LocationFix?) -> BorrowedPosition? {
        guard isRunning, group != nil else { return nil }
        let authorization = location.authorization
        guard authorization == .whenInUse || authorization == .always else { return nil }
        guard BorrowRule.ownFixIsPoor(ownFix, now: now) else { return nil }
        let candidates: [BorrowRule.Candidate] = proximityBook.proximities(now: now).compactMap { id, proximity in
            guard case .fix(let fix)? = friendTable.entries[id]?.position else { return nil }
            return BorrowRule.Candidate(id: id, fix: fix, proximity: proximity)
        }
        return BorrowRule.choose(candidates: candidates, current: borrowedPosition?.donor, now: now)
    }

    /// Recomputes `borrowedPosition` and logs when borrowing starts or ends. Returns whether it
    /// changed; the caller puts it into `selfState`. `ownFix` is the newest fix.
    @discardableResult
    private func refreshBorrowed(now: Date, ownFix: LocationFix?) -> Bool {
        let next = currentBorrow(now: now, ownFix: ownFix)
        guard next != borrowedPosition else { return false }
        if borrowedPosition == nil {
            appendLog("own position is poor: borrowing the position of a friend heard next to this phone")
        } else if next == nil {
            appendLog("stopped borrowing a friend's position")
        }
        borrowedPosition = next
        return true
    }

    /// Takes the borrowed position into account after anything it depends on changed. Updates
    /// `me` when it changed, and sends a position when borrowing is on.
    private func reevaluateBorrowing(now: Date) {
        guard refreshBorrowed(now: now, ownFix: location.lastFix) else { return }
        applyHeadingTarget()
        if borrowedPosition != nil {
            sendPositionIfDue(.groupFrame)
        }
    }

    // MARK: - Other callbacks (queue)

    private func handleNeighbourChange(_ change: NeighbourChange) {
        switch change {
        case .ready(let linkID, let session):
            readyLinks[linkID] = session
            appendLog("neighbour ready")
            if isRunning {
                // Catch-up for the new neighbour: a fresh position and a profile, on that link only.
                if let position = positionPacket(), let frame = seal(.position(position)) {
                    send(frame, toOnly: linkID)
                }
                if let profile = profilePacket(), let frame = seal(profile) {
                    send(frame, toOnly: linkID)
                }
                // Announcements need no group: every phone passes them on.
                resendAnnouncements(to: .only(linkID))
                noteMeetingMemberAppeared()
                // Drops that have not fired yet, with their passes.
                dropSync.neighbourReady(linkID)
            }
        case .gone(let linkID):
            // A link that never finished its hello may still have readings and a mapping.
            let wasReady = readyLinks.removeValue(forKey: linkID) != nil
            forgetProximity(ofLink: linkID)
            guard wasReady else { return }
            appendLog("link closed")
        }
        publishStatus()
        refreshDiagnostics()
    }

    /// The courier's reachability changed: log it (no payload, no tag) and report it. Each
    /// time the courier becomes reachable in a run, the profile is published at once, so
    /// friends reached only over the internet learn this phone's name.
    private func handleInternetStatusChange() {
        let reachability = courier?.status().reachability ?? .unknown
        let reachable = reachability == .reachable
        if isRunning, reachable != courierReachableInRun {
            courierReachableInRun = reachable
            if reachable {
                publishProfileToInternet()
            }
        }
        if reachability != loggedReachability {
            loggedReachability = reachability
            switch reachability {
            case .reachable: appendLog("internet reachable")
            case .unreachable: appendLog("internet unreachable")
            case .unknown: break
            }
        }
        publishStatus()
        refreshDiagnostics()
    }

    private func handleAvailability(_ availability: LinkLayerAvailability) {
        updateBluetooth(Self.bluetoothStatus(availability))
        publishStatus()
        refreshDiagnostics()
    }

    private func handleLocationEvent(_ event: LocationEvent) {
        switch event {
        case .fix(let fix):
            if selfState.updatedAt == nil {
                appendLog("first location fix")
            }
            // Never held back: it carries the newest heading, so a waiting one goes with it.
            // A good fix ends borrowing here; a poor one may start it.
            refreshBorrowed(now: clock.now(), ownFix: fix)
            selfState = Self.selfState(fix: fix, heading: headingTarget, borrowed: borrowedPosition)
            publishSelf()
            if !sendPositionIfDue(.locationFix) {
                publishMoveToInternetIfDue()
            }
            feedCrowdFix()
        case .heading(let reading):
            noteHeading(reading)
        case .headingUnavailable:
            // A reading in flight at `stop()` must not bring a stale heading back.
            guard isRunning else { return }
            forgetHeading()
            publishHeadingWhenAllowed()
        case .authorization(let authorization):
            updateLocationPermission(Self.permission(authorization))
            if authorization == .denied || authorization == .restricted {
                // Positions stop carrying the old fix (`usableFix`); the own view drops it,
                // and the heading, too.
                forgetHeading()
                if borrowedPosition != nil {
                    appendLog("stopped borrowing a friend's position")
                    borrowedPosition = nil
                }
                if selfState != SelfState() {
                    selfState = SelfState()
                    publishSelf()
                }
            }
            publishStatus()
        }
    }

    // MARK: - Heading (queue)

    /// A compass reading. A usable one becomes the heading to show (published when allowed);
    /// an unusable one starts the `headingUnusableGrace` wait, unless one is running or there
    /// is no heading to lose. Ignored while location is refused and while stopped (a reading
    /// still in flight at `stop()` must not bring a stale heading back).
    private func noteHeading(_ reading: HeadingReading?) {
        guard isRunning, locationPermission != .denied else { return }
        if let reading {
            cancelHeadingUnusableWait()
            headingTarget = reading
            publishHeadingWhenAllowed()
            return
        }
        guard headingTarget != nil, headingUnusableSince == nil else { return }
        headingUnusableSince = clock.now()
        let generation = headingUnusableGeneration
        headingUnusableWork = scheduler.schedule(after: Self.headingUnusableGrace) { [weak self] in
            self?.hop { $0.headingUnusableWaitEnded(generation: generation) }
        }
    }

    private func headingUnusableWaitEnded(generation: UInt64) {
        guard generation == headingUnusableGeneration, headingUnusableSince != nil else { return }
        forgetHeading()
        publishHeadingWhenAllowed()
    }

    private func cancelHeadingUnusableWait() {
        headingUnusableWork?.cancel()
        headingUnusableWork = nil
        headingUnusableSince = nil
        headingUnusableGeneration &+= 1
    }

    /// No heading from now on, until a usable reading comes. Publishes nothing by itself.
    private func forgetHeading() {
        cancelHeadingUnusableWait()
        headingTarget = nil
    }

    /// Publishes `headingTarget` now when `me` last published at least
    /// `headingPublishInterval` ago (or the wall clock went back); otherwise once that much
    /// time has passed, with whatever the target is then. One waiting publish at most.
    private func publishHeadingWhenAllowed() {
        if let last = lastSelfPublishAt {
            let elapsed = clock.now().timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.headingPublishInterval {
                guard headingPublishWork == nil else { return }
                let generation = headingPublishGeneration
                headingPublishWork = scheduler.schedule(after: Self.headingPublishInterval - elapsed) { [weak self] in
                    self?.hop { $0.headingPublishFired(generation: generation) }
                }
                return
            }
        }
        applyHeadingTarget()
    }

    private func headingPublishFired(generation: UInt64) {
        guard generation == headingPublishGeneration else { return }
        headingPublishWork = nil
        applyHeadingTarget()
    }

    /// Puts `headingTarget` and `borrowedPosition` into `selfState` and publishes it if that
    /// changed anything.
    private func applyHeadingTarget() {
        let next = SelfState(
            coordinate: selfState.coordinate,
            accuracyMeters: selfState.accuracyMeters,
            headingDegrees: headingTarget?.degrees,
            updatedAt: selfState.updatedAt,
            headingAccuracyDegrees: headingTarget?.accuracyDegrees,
            positionSource: borrowedPosition.map { .borrowed(from: $0.donor) } ?? .device,
            borrowedCoordinate: borrowedPosition?.coordinate,
            borrowedAccuracyMeters: borrowedPosition?.accuracyMeters
        )
        guard next != selfState else { return }
        selfState = next
        publishSelf()
    }

    /// Gives `selfState` to `me`. Every caller has put the newest heading into it, so a
    /// waiting heading publish is dropped.
    private func publishSelf() {
        headingPublishWork?.cancel()
        headingPublishWork = nil
        headingPublishGeneration &+= 1
        meOut.update(selfState)
        lastSelfPublishAt = clock.now()
        selfPublishCount += 1
    }

    private func handleLifecycle(_ event: AppLifecycleEvent) {
        switch event {
        case .didBecomeActive:
            appendLog("app became active")
            syncPrecisionForeground(active: true)
            location.setHeadingActive(true)
            reloadStoreIfUnavailable(trigger: "app became active")
            if !isRunning {
                // The flip job runs on the uptime clock, which stops while the phone sleeps:
                // apply a flip that is due by the wall clock now.
                applySharingFlipIfDue()
                armSharingFlipJob()
                publishStatus()
            }
            pruneAnnouncements()
            // The expiry job runs on the uptime clock too: time it again by the wall clock.
            armAnnouncementExpiry()
        case .didEnterBackground:
            appendLog("app entered background")
            syncPrecisionForeground(active: false)
            location.setHeadingActive(false)
        }
    }

    /// Loads the store again after a load reported it unavailable. When the state is
    /// found, it replaces whatever is in memory, except an organizer unlock or lock made in
    /// the meantime and the announcements notified or sent in the meantime, which are merged
    /// in and saved; the engine resumes as `init` would have: it restarts as
    /// `shouldResumeAfterRelaunch` says. Either way, the held announcement events then go out
    /// for the announcements not in the stored list. `trigger` is fixed
    /// English wording for the log. The tick retries quietly (`logsWhenStillUnavailable`
    /// false) so a long wait does not fill the log.
    private func reloadStoreIfUnavailable(trigger: String, logsWhenStillUnavailable: Bool = true) {
        guard !storeReadable else { return }
        switch store.load() {
        case .unavailable:
            if logsWhenStillUnavailable {
                appendLog("stored state still unavailable (\(trigger))")
            }
        case .empty:
            storeReadable = true
            organizerChangedWhileUnreadable = false
            appendLog("stored state readable, nothing stored (\(trigger))")
            releaseHeldAnnouncementEvents()
            save()
        case .found(let stored):
            storeReadable = true
            let codeInMemory = persisted.organizerCode
            let notifiedInMemory = persisted.notifiedAnnouncements
            let restored = Self.restore(stored, nowMillis: Self.millis(clock.now()))
            persisted = restored.state
            group = restored.group
            friendTable = restored.table
            // The loaded state wins, except for what was decided while it could not be read.
            var changed = false
            if organizerChangedWhileUnreadable, persisted.organizerCode != codeInMemory {
                persisted.organizerCode = codeInMemory
                changed = true
            }
            organizerChangedWhileUnreadable = false
            let merged = Self.addingNotified(notifiedInMemory, to: persisted.notifiedAnnouncements, now: clock.now())
            if merged != persisted.notifiedAnnouncements {
                persisted.notifiedAnnouncements = merged
                changed = true
            }
            if releaseHeldAnnouncementEvents() {
                changed = true
            }
            if changed {
                save()
            }
            groupDidChange()
            restoreOrganizer()
            applyCrowdSharing()
            appendLog("stored state loaded (\(trigger))")
            if isRunning {
                if !persisted.wasRunning {
                    persisted.wasRunning = true
                    save()
                }
                if group != nil {
                    sendPosition(trigger: nil, withProfile: true)
                }
            } else if shouldResumeAfterRelaunch {
                startTransports(logText: "restarted after the stored state became readable")
            } else {
                armSharingFlipJob()
            }
            publishFriends()
            publishStatus()
            refreshDiagnostics()
        }
    }

    private func updateBluetooth(_ status: BluetoothStatus) {
        guard status != bluetooth else { return }
        bluetooth = status
        appendLog("bluetooth availability: \(status)")
    }

    private func updateLocationPermission(_ permission: LocationPermission) {
        guard permission != locationPermission else { return }
        locationPermission = permission
        appendLog("location authorization: \(permission)")
        applyCrowdSharing()
        feedCrowdFix()
    }

    // MARK: - Crowd (queue)

    /// The reporter shares while the user's consent is on and location is not refused.
    private func applyCrowdSharing() {
        crowdReporter?.setSharing(persisted.crowdSharing && locationPermission != .denied)
    }

    /// Gives the reporter the fix positions may carry (`usableFix`), or nil.
    private func feedCrowdFix() {
        guard let crowdReporter else { return }
        let fix = usableFix()
        crowdHasFix = fix != nil
        crowdReporter.update(fix: fix.map { (coordinate: $0.coordinate, accuracyMeters: $0.accuracyMeters, time: $0.timestamp) })
    }

    /// A failed crowd report or fetch. `line` is fixed wording and an error type name; the
    /// same line is logged at most once per `crowdFailureLogInterval`.
    private func noteCrowdFailure(_ line: String) {
        let now = clock.now()
        if let last = crowdFailureLoggedAt[line] {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.crowdFailureLogInterval { return }
        }
        if crowdFailureLoggedAt.count >= 16 {
            crowdFailureLoggedAt.removeAll()
        }
        crowdFailureLoggedAt[line] = now
        appendLog(line)
    }

    // MARK: - Resuming (queue)

    /// Whether the stored state asks for the transports to come back without `start()` (a
    /// relaunch by iOS): it was running, and either there is a group or crowd reporting
    /// needs no group (consent on, with a crowd service).
    private var shouldResumeAfterRelaunch: Bool {
        persisted.wasRunning && (group != nil || (crowdReporter != nil && persisted.crowdSharing))
    }

    // MARK: - Organizer (queue)

    /// The credentials for `code` when their public key is `key`; nil otherwise, for an empty
    /// code, and without a key.
    private static func organizerCredentials(code: String, matching key: OrganizerPublicKey?) -> OrganizerCredentials? {
        guard let key, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let credentials = OrganizerCredentials(code: code)
        return credentials.publicKey == key.rawValue ? credentials : nil
    }

    /// Unlocks organizer mode from the stored code. A stored code that does not match the
    /// configured key (none, or another one) leaves organizer mode off but is kept: one launch
    /// of a build without the key must not erase it. Only `lockOrganizer()` erases it.
    private func restoreOrganizer() {
        guard let code = persisted.organizerCode else {
            organizer = nil
            return
        }
        organizer = Self.organizerCredentials(code: code, matching: organizerKey)
        if organizer == nil {
            appendLog("stored organizer code does not match the configured key: organizer mode off")
        }
    }

    /// An unlock or lock while the store cannot be read: remembered so it wins at the load.
    private func noteOrganizerChoice() {
        if !storeReadable {
            organizerChangedWhileUnreadable = true
        }
    }

    /// The backend token of the unlocked credentials. Any queue but the engine's.
    private func organizerToken() throws -> String {
        guard let token = queue.sync(execute: { organizer?.backendToken }) else {
            throw VenueError.notOrganizer
        }
        return token
    }

    /// The unlocked organizer credentials, for Drop Sync (FriendFinderEngine+Drop.swift).
    /// Any queue but the engine's.
    func organizerCredentialsForDrops() -> OrganizerCredentials? {
        queue.sync { organizer }
    }

    private func sendAnnouncementOnQueue(text: String, kind: AnnouncementKind, validMinutes: Int) throws -> Announcement {
        guard let organizer else { throw AnnouncementError.notOrganizer }
        let now = clock.now()
        let id = UInt64.random(in: UInt64.min...UInt64.max)
        let parts = try AnnouncementCodec.makeParts(
            id: id,
            kind: kind,
            text: text,
            issuedAt: now,
            validMinutes: validMinutes,
            credentials: organizer
        )
        let seconds = now.timeIntervalSince1970.rounded(.down)
        let issuedAt = Date(timeIntervalSince1970: seconds)
        let expiresAt = issuedAt.addingTimeInterval(TimeInterval(validMinutes) * 60)
        // Remembered as notified, so no event comes for it, after a relaunch either.
        if rememberNotified(id: id, expiresAt: expiresAt, now: now) {
            save()
        }
        var sent: Announcement?
        let key = organizer.verifyingKey
        let signed = parts.compactMap { AnnouncementCodec.decodePart($0, key: key) }
        for part in signed {
            if case .completed(let announcement) = announcementStore.accept(part, now: now) {
                sent = announcement
            }
        }
        publishAnnouncements()
        appendLog("announcement sent: \(parts.count) parts")
        sendAnnouncementParts(signed, to: .all)
        let generation = runGeneration
        for delay in Self.announcementCopyDelays {
            nextAnnouncementCopyID &+= 1
            let copyID = nextAnnouncementCopyID
            pendingAnnouncementCopies[copyID] = scheduler.schedule(after: delay) { [weak self] in
                self?.hop { $0.sendAnnouncementCopy(copyID, parts: signed, generation: generation) }
            }
        }
        venueSync?.uploadAnnouncement(parts: parts)
        return sent ?? Announcement(
            id: id,
            kind: kind,
            text: text.trimmingCharacters(in: .whitespacesAndNewlines),
            issuedAt: issuedAt,
            expiresAt: expiresAt
        )
    }

    /// A later copy of an announcement this phone sent: only in the run it was sent in.
    private func sendAnnouncementCopy(_ copyID: UInt64, parts: [AnnouncementPart], generation: UInt64) {
        guard pendingAnnouncementCopies.removeValue(forKey: copyID) != nil,
              isRunning, generation == runGeneration else { return }
        sendAnnouncementParts(parts, to: .all)
    }

    // MARK: - Announcements (queue)

    /// Verifies one part with the configured key and offers it to the store. A part that
    /// verifies is held as seen by the mesh until it expires (rule 4a), so no neighbour's copy
    /// of it comes through again. A part that completes an announcement goes to
    /// `noteCompleted` (the event, at most once per install). Returns the part when it was
    /// new (kept, or completing).
    @discardableResult
    private func acceptAnnouncementPart(_ bytes: Data, now: Date) -> AnnouncementPart? {
        guard let organizerKey else {
            announcementCounters.ignoredWithoutKey += 1
            return nil
        }
        guard let part = AnnouncementCodec.decodePart(bytes, key: organizerKey) else {
            announcementCounters.invalid += 1
            return nil
        }
        mesh.holdAnnouncementContent(bytes, until: part.expiresAt)
        switch announcementStore.accept(part, now: now) {
        case .duplicate:
            announcementCounters.duplicates += 1
            return nil
        case .rejected:
            announcementCounters.rejected += 1
            return nil
        case .stored:
            announcementCounters.stored += 1
            return part
        case .completed(let announcement):
            announcementCounters.completed += 1
            noteCompleted(announcement)
            publishAnnouncements()
            return part
        }
    }

    /// Emits `announcementReceived` unless the announcement is in the notified list (reported
    /// before, or sent by this phone), and adds it there, saving once per new ID (once per
    /// batch while `savingNotifiedLater`). While the store cannot be read the stored list is unknown: the event waits
    /// (`releaseHeldAnnouncementEvents`).
    private func noteCompleted(_ announcement: Announcement) {
        guard !persisted.notifiedAnnouncements.contains(where: { $0.id == announcement.id }) else { return }
        guard storeReadable else {
            if !heldAnnouncementEvents.contains(where: { $0.id == announcement.id }) {
                heldAnnouncementEvents.append(announcement)
                if heldAnnouncementEvents.count > Self.maxNotifiedAnnouncements {
                    heldAnnouncementEvents.removeFirst(heldAnnouncementEvents.count - Self.maxNotifiedAnnouncements)
                }
            }
            return
        }
        if rememberNotified(id: announcement.id, expiresAt: announcement.expiresAt, now: clock.now()) {
            if savingNotifiedLater {
                notifiedUnsaved = true
            } else {
                save()
            }
        }
        emitAnnouncementEvent(announcement)
    }

    private func emitAnnouncementEvent(_ announcement: Announcement) {
        announcementCounters.events += 1
        eventsOut.send(.announcementReceived(announcement))
        appendLog("announcement received")
    }

    /// The store became readable and `persisted` holds the stored list: emits the held events
    /// of the announcements still valid and not in that list, and adds them to it. Does not
    /// save. Returns whether the list changed.
    @discardableResult
    private func releaseHeldAnnouncementEvents() -> Bool {
        let held = heldAnnouncementEvents
        heldAnnouncementEvents.removeAll()
        let now = clock.now()
        var changed = false
        for announcement in held where announcement.isValid(at: now) {
            guard !persisted.notifiedAnnouncements.contains(where: { $0.id == announcement.id }) else { continue }
            if rememberNotified(id: announcement.id, expiresAt: announcement.expiresAt, now: now) {
                changed = true
            }
            emitAnnouncementEvent(announcement)
        }
        return changed
    }

    /// Adds one entry to the notified list (see `addingNotified`). Returns whether the list
    /// changed; the caller saves.
    private func rememberNotified(id: UInt64, expiresAt: Date, now: Date) -> Bool {
        let entry = PersistedState.NotifiedAnnouncement(id: id, expiresAt: expiresAt)
        let updated = Self.addingNotified([entry], to: persisted.notifiedAnnouncements, now: now)
        guard updated != persisted.notifiedAnnouncements else { return false }
        persisted.notifiedAnnouncements = updated
        return true
    }

    /// `base` plus the entries of `extra` whose ID it lacks; `base` itself when there are none.
    /// When something is added, the entries expired at `now` are dropped and, above
    /// `maxNotifiedAnnouncements`, those of `base` that expire first: never one just added.
    static func addingNotified(
        _ extra: [PersistedState.NotifiedAnnouncement],
        to base: [PersistedState.NotifiedAnnouncement],
        now: Date
    ) -> [PersistedState.NotifiedAnnouncement] {
        var known = Set(base.map(\.id))
        var added = Set<UInt64>()
        var list = base
        for entry in extra where known.insert(entry.id).inserted {
            list.append(entry)
            added.insert(entry.id)
        }
        guard !added.isEmpty else { return base }
        list.removeAll { now >= $0.expiresAt }
        let excess = list.count - maxNotifiedAnnouncements
        guard excess > 0 else { return list }
        let evicted = Set(
            list.filter { !added.contains($0.id) }
                .sorted { $0.expiresAt < $1.expiresAt }
                .prefix(excess)
                .map(\.id)
        )
        list.removeAll { evicted.contains($0.id) }
        if list.count > maxNotifiedAnnouncements {
            // More added at once than the bound holds: keep those that expire last.
            let kept = Set(list.sorted { $0.expiresAt > $1.expiresAt }.prefix(maxNotifiedAnnouncements).map(\.id))
            list.removeAll { !kept.contains($0.id) }
        }
        return list
    }

    /// Announcements the venue service fetched, newest first: verified and stored like
    /// Bluetooth ones; the new parts of the newest `announcementResendLimit` then go out over
    /// Bluetooth at once.
    private func handleVenueAnnouncements(_ announcements: [[Data]]) {
        let now = clock.now()
        var fresh: [AnnouncementPart] = []
        // One fetch can complete many announcements: the notified list is saved once, after them.
        savingNotifiedLater = true
        defer {
            savingNotifiedLater = false
            if notifiedUnsaved {
                notifiedUnsaved = false
                save()
            }
        }
        for (index, parts) in announcements.enumerated() {
            for bytes in parts {
                if let part = acceptAnnouncementPart(bytes, now: now), index < Self.announcementResendLimit {
                    fresh.append(part)
                }
            }
        }
        guard isRunning, !fresh.isEmpty else { return }
        sendAnnouncementParts(fresh, to: .all)
    }

    /// Each part in a fresh frame of its own (ttl from the mesh config). The mesh holds each
    /// part as seen until it expires (rule 4a).
    private func sendAnnouncementParts(_ parts: [AnnouncementPart], to target: LinkTarget) {
        guard isRunning else { return }
        for part in parts {
            let bytes = part.rawValue
            let header = mesh.makeHeader(type: .announcement, payloadLength: bytes.count)
            mesh.send(MeshFrame(header: header, payload: bytes), to: target, announcementValidUntil: part.expiresAt)
            announcementCounters.framesSent += 1
        }
    }

    /// Every part of the newest `announcementResendLimit` valid announcements. Returns how
    /// many parts went out.
    @discardableResult
    private func resendAnnouncements(to target: LinkTarget) -> Int {
        guard isRunning else { return 0 }
        let parts = announcementStore.signedParts(at: clock.now())
            .prefix(Self.announcementResendLimit)
            .flatMap { $0 }
        sendAnnouncementParts(parts, to: target)
        return parts.count
    }

    /// The next re-send round, `announcementResendInterval` plus jitter from now.
    private func scheduleAnnouncementRound() {
        announcementRoundWork?.cancel()
        let generation = runGeneration
        let jitter = min(Self.announcementResendJitter, max(0, announcementJitter()))
        let delay = Self.announcementResendInterval + (jitter.isFinite ? jitter : 0)
        announcementRoundWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.announcementRoundFired(generation: generation) }
        }
    }

    private func announcementRoundFired(generation: UInt64) {
        guard isRunning, generation == runGeneration else { return }
        announcementRoundWork = nil
        runAnnouncementRound()
        scheduleAnnouncementRound()
    }

    /// Re-sends the valid announcements to all links, unless the last round was less than
    /// `announcementResendMinimumGap` ago (a clock that went back does not block it). A round
    /// with no neighbour or nothing to send does not count. Returns whether it sent anything.
    @discardableResult
    private func runAnnouncementRound() -> Bool {
        guard isRunning else { return false }
        let now = clock.now()
        if let last = lastAnnouncementRoundAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= 0, elapsed < Self.announcementResendMinimumGap {
                announcementCounters.roundsSkipped += 1
                return false
            }
        }
        pruneAnnouncements()
        guard !readyLinks.isEmpty, resendAnnouncements(to: .all) > 0 else { return false }
        lastAnnouncementRoundAt = now
        announcementCounters.rounds += 1
        return true
    }

    private func cancelAnnouncementSends() {
        announcementRoundWork?.cancel()
        announcementRoundWork = nil
        for work in pendingAnnouncementCopies.values { work.cancel() }
        pendingAnnouncementCopies.removeAll()
    }

    /// Drops expired announcements and publishes the list if it changed.
    private func pruneAnnouncements() {
        announcementStore.prune(now: clock.now())
        publishAnnouncements()
    }

    /// Publishes the valid announcements when they changed, and then re-arms the expiry job.
    private func publishAnnouncements() {
        let current = announcementStore.active(at: clock.now())
        guard current != publishedAnnouncements else { return }
        publishedAnnouncements = current
        announcementsOut.update(current)
        armAnnouncementExpiry()
    }

    /// One job at the next expiry of a published announcement, running or stopped (no tick
    /// runs while stopped). Cancels any earlier job.
    private func armAnnouncementExpiry() {
        announcementExpiryWork?.cancel()
        announcementExpiryWork = nil
        announcementExpiryGeneration &+= 1
        guard let next = publishedAnnouncements.map(\.expiresAt).min() else { return }
        let generation = announcementExpiryGeneration
        let delay = max(0, next.timeIntervalSince(clock.now()))
        announcementExpiryWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.announcementExpiryFired(generation: generation) }
        }
    }

    private func announcementExpiryFired(generation: UInt64) {
        guard generation == announcementExpiryGeneration else { return }
        announcementExpiryWork = nil
        pruneAnnouncements()
        // When the scheduler ran ahead of the wall clock nothing expired yet: wait for the rest.
        armAnnouncementExpiry()
    }

    // MARK: - Timed sharing while stopped (queue)

    /// While stopped, no tick runs: a timed share or pause gets one job at its flip time,
    /// so the `status` stream shows the flip on time. Cancels any earlier job.
    private func armSharingFlipJob() {
        sharingFlipWork?.cancel()
        sharingFlipWork = nil
        sharingFlipGeneration &+= 1
        guard !isRunning, let flipsAt = persisted.sharingFlipsAt else { return }
        let generation = sharingFlipGeneration
        let delay = max(0, flipsAt.timeIntervalSince(clock.now()))
        sharingFlipWork = scheduler.schedule(after: delay) { [weak self] in
            self?.hop { $0.sharingFlipJobFired(generation: generation) }
        }
    }

    private func sharingFlipJobFired(generation: UInt64) {
        guard generation == sharingFlipGeneration, !isRunning else { return }
        sharingFlipWork = nil
        applySharingFlipIfDue()
        publishStatus()
        if persisted.sharingFlipsAt != nil {
            // The scheduler ran ahead of the wall clock: wait for the rest.
            armSharingFlipJob()
        }
    }

    // MARK: - Output (queue)

    /// The sharing state is derived from the clock, so a timed share or pause shows as
    /// flipped once its time has passed even while stopped (the stored value flips at the
    /// next tick or position).
    private func makeStatus() -> FriendFinderStatus {
        let sharing = effectiveSharing(now: clock.now())
        return FriendFinderStatus(
            isRunning: isRunning,
            bluetooth: bluetooth,
            location: locationPermission,
            // The courier keeps its last reachability after stop(): a stopped finder reads false.
            internetReachable: isRunning && (courier?.status().reachable ?? false),
            nearbyLinkCount: readyLinks.count,
            isSharing: sharing.isSharing,
            sharingResumesAt: sharing.flipsAt,
            displayName: persisted.displayName,
            group: group.map { GroupSummary(tag: $0.cipher.tag, myID: $0.memberID) },
            isCrowdSharing: persisted.crowdSharing,
            crowdAvailable: crowdReporter != nil,
            nearbyPhoneCount: isRunning ? nearbyPhoneCount : 0,
            isOrganizer: organizer != nil,
            venueAvailable: venueSync != nil,
            announcementsAvailable: organizerKey != nil
        )
    }

    private func effectiveSharing(now: Date) -> (isSharing: Bool, flipsAt: Date?) {
        if let flipsAt = persisted.sharingFlipsAt, now >= flipsAt {
            return (!persisted.isSharing, nil)
        }
        return (persisted.isSharing, persisted.sharingFlipsAt)
    }

    private func publishStatus() {
        statusOut.update(makeStatus())
    }

    private func publishFriends() {
        let now = clock.now()
        publishedProximity = proximitySignature(now: now)
        friendsOut.update(friendStates(now: now))
        friendsPublishCount += 1
    }

    private func refreshDiagnostics() {
        let neighbours = mesh.neighbours()
        let links = link.links()
            .sorted { $0.id.rawValue < $1.id.rawValue }
            .map { info in
                Diagnostics.Link(
                    id: info.id.rawValue,
                    role: info.role == .central ? .central : .peripheral,
                    rssi: info.rssi,
                    writeLimit: info.writeLimit,
                    neighbourSession: neighbours[info.id]?.description
                )
            }
        let counters = mesh.counters()
        let internetStatus = courier?.status()
        diagnosticsValue = Diagnostics(
            links: links,
            framesSent: counters.sent,
            framesReceived: counters.received,
            framesRelayed: counters.relayed,
            framesDropped: counters.dropped,
            lastBluetoothFrameAt: lastBluetoothFrameAt,
            lastInternetPacketAt: internetStatus?.lastPacketAt,
            lastInternetPublishAt: internetStatus?.lastPublishAt,
            lastInternetError: internetStatus?.lastError,
            recentLog: recentLog
        )
        diagnosticsOut.update(diagnosticsValue)
    }

    /// Adds a line to `Diagnostics.recentLog` and to the unified log. `text` must be fixed
    /// English wording plus counts or enum names: never a coordinate, key, name or packet bytes.
    private func appendLog(_ text: String) {
        let line = "\(Self.timestampStyle.format(clock.now())) \(text)"
        recentLog.append(line)
        if recentLog.count > Self.logCapacity {
            recentLog.removeFirst(recentLog.count - Self.logCapacity)
        }
        Log.engine.info("\(text, privacy: .public)")
    }

    /// Does nothing while the store is unavailable, so a state built without the stored
    /// one can never overwrite it.
    private func save() {
        guard storeReadable else { return }
        store.save(persisted)
    }

    private func hop(_ work: @escaping @Sendable (FriendFinderEngine) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            work(self)
        }
    }

    // MARK: - Mapping

    /// The configuration with its intervals clamped: Bluetooth sends at least 0.5 s apart,
    /// internet sends and fetches at least 1 s apart, a profile at least with every position,
    /// a move threshold of at least 0 m. A value that is not finite takes the default.
    static func effectiveConfiguration(_ requested: FriendFinderConfiguration) -> FriendFinderConfiguration {
        let defaults = FriendFinderConfiguration()
        var effective = requested
        effective.bluetoothSendInterval = clampedInterval(
            requested.bluetoothSendInterval, minimum: minimumBluetoothSendInterval, fallback: defaults.bluetoothSendInterval)
        effective.internetSendInterval = clampedInterval(
            requested.internetSendInterval, minimum: minimumInternetInterval, fallback: defaults.internetSendInterval)
        effective.internetFetchInterval = clampedInterval(
            requested.internetFetchInterval, minimum: minimumInternetInterval, fallback: defaults.internetFetchInterval)
        effective.profileEveryNthPosition = max(1, requested.profileEveryNthPosition)
        effective.internetMoveThresholdMeters = requested.internetMoveThresholdMeters.isFinite
            ? max(0, requested.internetMoveThresholdMeters)
            : defaults.internetMoveThresholdMeters
        return effective
    }

    private static func clampedInterval(_ value: TimeInterval, minimum: TimeInterval, fallback: TimeInterval) -> TimeInterval {
        guard value.isFinite else { return fallback }
        return max(minimum, value)
    }

    /// The in-memory state for a stored one. A stored key of the wrong size is forgotten
    /// rather than run with; restored friends count as heard at `nowMillis`.
    private static func restore(
        _ stored: PersistedState,
        nowMillis: UInt64
    ) -> (state: PersistedState, group: GroupContext?, table: FriendTable) {
        var state = stored
        let group = stored.group.flatMap(makeGroupContext)
        if stored.group != nil, group == nil {
            state.group = nil
            state.knownFriends = []
        }
        let table = group == nil ? FriendTable() : FriendTable(restoring: state.knownFriends, nowMillis: nowMillis)
        return (state, group, table)
    }

    private static func makeGroupContext(_ stored: PersistedState.Group) -> GroupContext? {
        guard let key = GroupKey(rawValue: stored.key) else { return nil }
        return GroupContext(key: key, cipher: GroupCipher(key: key), memberID: FriendID(rawValue: stored.memberID))
    }

    static func bluetoothStatus(_ availability: LinkLayerAvailability) -> BluetoothStatus {
        switch availability {
        case .unknown: return .unknown
        case .unsupported: return .unsupported
        case .unauthorized: return .unauthorized
        case .poweredOff: return .poweredOff
        case .ready: return .ready
        }
    }

    static func permission(_ authorization: LocationAuthorization) -> LocationPermission {
        switch authorization {
        case .notDetermined: return .notDetermined
        case .denied, .restricted: return .denied
        case .whenInUse: return .whenInUse
        case .always: return .always
        }
    }

    /// Metres to the wire's 0–254, rounded; nil (unknown) for a negative or non-finite value.
    static func wireAccuracy(_ meters: Double) -> UInt8? {
        guard meters.isFinite, meters >= 0 else { return nil }
        return UInt8(min(254, meters.rounded()))
    }

    private static func selfState(fix: LocationFix?, heading: HeadingReading?, borrowed: BorrowedPosition? = nil) -> SelfState {
        SelfState(
            coordinate: fix?.coordinate,
            accuracyMeters: fix?.accuracyMeters,
            headingDegrees: heading?.degrees,
            updatedAt: fix?.timestamp,
            headingAccuracyDegrees: heading?.accuracyDegrees,
            positionSource: borrowed.map { .borrowed(from: $0.donor) } ?? .device,
            borrowedCoordinate: borrowed?.coordinate,
            borrowedAccuracyMeters: borrowed?.accuracyMeters
        )
    }

    private static func millis(_ date: Date) -> UInt64 {
        UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded(.down)))
    }
}
