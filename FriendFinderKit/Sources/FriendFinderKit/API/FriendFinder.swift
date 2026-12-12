import Foundation

/// The single entry point a host app uses: shows the direction and distance to friends in a group.
///
/// Every stream property returns a NEW `AsyncStream` on each access. The implementation replays
/// the current value to the new stream first, then yields later changes.
public protocol FriendFinder: AnyObject, Sendable {
    /// Asks for permissions and starts the transports.
    ///
    /// Calling it while already running does not throw: it checks the permissions again,
    /// reports them through `status`, and returns.
    ///
    /// Bluetooth authorization is only known after the system's first prompt has been
    /// answered, so `FriendFinderError.bluetoothUnauthorized` is thrown only when a refusal
    /// is already known when `start()` is called. Otherwise `start()` succeeds and a
    /// refusal shows up later as `FriendFinderStatus.bluetooth == .unauthorized`.
    /// - Throws: `FriendFinderError`, for example when location is already refused, or
    ///   Bluetooth is already known to be refused, and the finder is not running.
    func start() async throws

    /// Stops all transports and location updates.
    func stop()

    /// Leaves any current group and creates a new one.
    /// - Returns: The invite to show as a QR code.
    func createGroup() -> GroupInvite

    /// Joins the group described by `invite`, leaving any current group.
    /// - Throws: `FriendFinderError`.
    func join(_ invite: GroupInvite) throws

    /// Leaves the current group. Does nothing when in no group.
    func leaveGroup()

    /// The invite of the current group, to show the QR code again. `nil` when in no group.
    func currentInvite() -> GroupInvite?

    /// Sets the name other members see.
    func setDisplayName(_ name: String)

    /// The group members and their latest known state. A new stream on each access.
    var friends: AsyncStream<[FriendState]> { get }

    /// This device's own position and heading. A new stream on each access.
    var me: AsyncStream<SelfState> { get }

    /// One-off events such as received pings. A new stream on each access.
    ///
    /// `pingReceived` arrives when a friend pings this device, at most once per friend per
    /// 10 seconds, with the friend's name as known so far (empty when no profile has
    /// arrived yet); a ping sent more than 30 seconds before it arrives is ignored.
    /// `announcementReceived` arrives once per organizer announcement per install, relaunches
    /// included, when it becomes complete and verified on this device (never for one this
    /// device sent); while the stored state cannot be read it waits until it can. Events are
    /// not replayed to a stream opened later. Each stream keeps up to 128 events its reader
    /// has not taken yet, enough for a full store of announcements arriving at once.
    var events: AsyncStream<FriendFinderEvent> { get }

    /// Permissions, connectivity and group status. A new stream on each access.
    var status: AsyncStream<FriendFinderStatus> { get }

    /// Technical details for a debug screen. A new stream on each access.
    var diagnostics: AsyncStream<Diagnostics> { get }

    /// Sends a "come to me" ping to one friend.
    ///
    /// The ping goes over Bluetooth and, when there is an internet transport, over the
    /// internet. Because a single packet can be lost, it is sent three times, 1.5 seconds
    /// apart; the friend gets one `FriendFinderEvent.pingReceived`. Returns once the first
    /// copy is handed over. Pausing position sharing does not block pings.
    ///
    /// Does nothing when the finder is not running or is in no group.
    /// - Parameter friend: The member to ping, from `FriendState.id`.
    func ping(_ friend: FriendID) async

    /// Turns position sharing on or off.
    ///
    /// `setSharing(false, until: t)` pauses and resumes at `t`; `setSharing(true, until: t)`
    /// shares and pauses at `t`. The setting, `until` included, survives a relaunch.
    /// It does not affect crowd reports, which have their own consent (`setCrowdSharing(_:)`).
    /// - Parameters:
    ///   - on: `false` pauses sharing.
    ///   - until: When sharing flips back to the opposite state; `nil` means until changed.
    func setSharing(_ on: Bool, until: Date?)

    /// Crowd density around this device. A new stream on each access; it yields the current
    /// snapshot first, then each change. Part of the crowd feature.
    ///
    /// Counts come from the `CrowdService` given to `FriendFinderFactory.make(crowd:)`, about
    /// every 30 seconds while the finder runs and has a location fix, whether or not this
    /// device contributes (`setCrowdSharing(_:)`). Without a crowd service, or while
    /// stopped, it yields `CrowdSnapshot.empty`. The rough count of phones running the app
    /// nearby, which needs no server, is `FriendFinderStatus.nearbyPhoneCount`.
    var crowd: AsyncStream<CrowdSnapshot> { get }

    /// Turns contributing to crowd density on or off. Part of the crowd feature.
    ///
    /// This is a consent of its own, off by default, and remembered across launches. While on
    /// and running, this device reports its ~50 m grid cell, under a random token that changes
    /// every 10 minutes, to the crowd service about once a minute; never a name, a group or
    /// an exact position. No group is needed. Nothing is reported while location permission
    /// is denied, even when on. It is independent of `setSharing(_:until:)`: pausing position
    /// sharing with friends does not stop crowd reports, and turning crowd sharing off does
    /// not pause position sharing. Without a crowd service the choice is still remembered
    /// (`FriendFinderStatus.isCrowdSharing`) but nothing is sent.
    ///
    /// Turning it off stops the reports, not the counts: with a crowd service, the counts for
    /// `crowd` are fetched around this device's current grid cell whatever this setting is,
    /// so the crowd service sees that cell (without a token, from this device's IP address)
    /// about every 30 seconds while the finder runs and location is permitted.
    func setCrowdSharing(_ on: Bool)

    /// Organizer announcements valid now, newest first. A new stream on each access; it yields
    /// the current list first, then each change.
    ///
    /// An announcement is shown only when it is complete and its signature verifies against
    /// `FriendFinderConfiguration.organizerPublicKeyHex`; anything else is dropped. They arrive
    /// over Bluetooth, phone to phone, and through the venue service when there is one. An
    /// announcement leaves the list when it expires. Without an organizer public key it stays
    /// empty (`FriendFinderStatus.announcementsAvailable` is false).
    var announcements: AsyncStream<[Announcement]> { get }

    /// The organizer's places with how crowded each is. A new stream on each access; it yields
    /// the current snapshot first, then each change.
    ///
    /// Places come from the `VenueService` given to `FriendFinderFactory.make(venue:)`; they
    /// need the backend. It yields `PlacesSnapshot.empty` until the first successful fetch,
    /// and always without a venue service (`FriendFinderStatus.venueAvailable` is false).
    var places: AsyncStream<PlacesSnapshot> { get }

    /// Unlocks organizer mode with the organizer's secret code.
    ///
    /// Returns true when the public key derived from `code` equals
    /// `FriendFinderConfiguration.organizerPublicKeyHex`; false otherwise, and always false
    /// without a configured key. The unlocked state is remembered across launches until
    /// `lockOrganizer()`, and shows as `FriendFinderStatus.isOrganizer`; a launch whose
    /// configured key does not match leaves organizer mode off but keeps the code. The code is
    /// never logged or sent anywhere.
    func unlockOrganizer(code: String) -> Bool

    /// Leaves organizer mode and forgets the stored organizer credentials on this phone. The
    /// only call that erases them.
    func lockOrganizer()

    /// Signs and sends an organizer announcement to every phone, over Bluetooth and, when there
    /// is a venue service, through the backend.
    ///
    /// The returned announcement is not delivered as `FriendFinderEvent.announcementReceived`
    /// on this phone, but it appears in `announcements`.
    /// - Parameters:
    ///   - text: Trimmed of surrounding whitespace; at most 304 UTF-8 bytes.
    ///   - kind: What it is about.
    ///   - validMinutes: How long it is shown, 1...1440 minutes.
    /// - Throws: `AnnouncementError.notOrganizer` unless organizer mode is unlocked;
    ///   `.emptyText`, `.textTooLong` (over 304 UTF-8 bytes), `.invalidDuration` (outside
    ///   1...1440).
    func sendAnnouncement(text: String, kind: AnnouncementKind, validMinutes: Int) async throws -> Announcement

    /// Creates (`id == nil`) or replaces the place `id`. Organizer only; needs the backend.
    /// - Returns: The place id, 16 lowercase hex characters.
    /// - Throws: checked in this order: `VenueError.notOrganizer` unless organizer mode is
    ///   unlocked (also with no venue service); then `.invalidPlace` when
    ///   `PlaceDraft.validated()` refuses the draft; then `.unavailable` with no venue service
    ///   or when the backend cannot be reached.
    func savePlace(_ draft: PlaceDraft, id: String?) async throws -> String

    /// Deletes the place `id`. Organizer only; needs the backend.
    /// - Throws: checked in this order: `VenueError.notOrganizer` unless organizer mode is
    ///   unlocked (also with no venue service); then `.unavailable` with no venue service; then
    ///   `.invalidPlace` when `id` is not 16 lowercase hex characters; `.unavailable` when the
    ///   backend cannot be reached.
    func deletePlace(id: String) async throws

    /// Anonymous totals for the organizer's dashboard: the organizer sees totals, never people.
    /// Organizer only; needs the backend.
    /// - Throws: checked in this order: `VenueError.notOrganizer` unless organizer mode is
    ///   unlocked (also with no venue service); then `.unavailable` with no venue service or
    ///   when the backend cannot be reached.
    func venueStats() async throws -> VenueStats

    // MARK: Meeting point ("Ne vedem aici")

    /// Sets the group's meeting point, replacing any earlier one. Every member of the group sees it.
    /// - Parameters:
    ///   - coordinate: Where the group meets.
    ///   - label: A short text (at most 32 bytes of UTF-8), or `nil`.
    func setMeetingPoint(_ coordinate: Coordinate, label: String?) async

    /// Removes the group's meeting point for every member.
    func clearMeetingPoint() async

    /// The group's meeting point, `nil` when there is none. Replays the current value to each new
    /// subscriber.
    var meetingPoint: AsyncStream<MeetingPoint?> { get }

    /// The group's meeting point right now.
    func currentMeetingPoint() async -> MeetingPoint?

    // MARK: Seeking ("te caută" and "a văzut")

    /// Tells `friend` that this user is looking for them. Repeats quietly while active and
    /// replaces any earlier search.
    func startSeeking(_ friend: FriendID) async

    /// Ends the search this user started.
    func stopSeeking() async

    /// This user saw the notice that `friend` is looking for them: sends "seen" back.
    func acknowledgeSeek(from friend: FriendID) async

    /// The search this user started, `nil` when none. Replays the current value to new subscribers.
    var seeking: AsyncStream<SeekState?> { get }

    /// Who is looking for this user now. An entry expires when the seeker stops or after 2 minutes
    /// without a refresh. Replays the current value to new subscribers.
    var incomingSeeks: AsyncStream<[IncomingSeek]> { get }

    // MARK: Precision finding (UWB)

    /// Starts ranging `friend` with ultra-wideband radios.
    func startPrecisionFinding(_ friend: FriendID) async

    /// Stops precision finding.
    func stopPrecisionFinding() async

    /// The state of precision finding. Replays the current value; `PrecisionState.idle` when
    /// nothing runs.
    var precision: AsyncStream<PrecisionState> { get }

    /// `true` when this phone has the hardware for precision finding.
    var isPrecisionSupported: Bool { get }
    /// Asks for the Nearby Interaction permission ahead of time, so precision finding can
    /// take over by itself when a friend comes close.
    func requestPrecisionPermission() async

    // MARK: Joining by bringing two phones together

    /// Opens the pairing mode for 60 seconds, in the foreground only: this phone looks for another
    /// phone in the opposite mode held next to it, and both people compare four digits (see
    /// `PairingPhase`). `.inviter` needs a group; `.joiner` may be in one, and then the engine
    /// leaves it before joining the other (the screen asks first). Starting while a mode is
    /// open ends that one first. Does nothing when the finder is not running, or, for an
    /// inviter, when it is in no group.
    func startPairing(_ role: PairingRole) async

    /// This person looked at the OTHER phone and it shows the same four digits ("E același cod").
    /// Acts only while `PairingPhase.showingCode` is the phase.
    func confirmPairingCode() async

    /// This person sees different digits ("E alt cod"). Ends the attempt as
    /// `PairingFailure.codeRejected` and tells the other phone. Acts only while a code is shown.
    func rejectPairingCode() async

    /// Ends the mode: after it the phase is `.idle`. Also the way to clear a finished attempt
    /// (`.done`, `.failed`) after the screen has shown it. Does nothing when idle.
    func cancelPairing() async

    /// What the pairing screen shows. Replays the current phase to each new subscriber; `.idle`
    /// when nothing runs. A finished attempt (`.done`, `.failed`) stays until the next
    /// `startPairing` or `cancelPairing`. The code in `.showingCode` is shown on screen only.
    var pairing: AsyncStream<PairingPhase> { get }

    /// Sends an SOS to the group.
    /// Out of scope for the demo: not implemented, and calling it does nothing.
    func sendSOS() async
}

extension FriendFinder {
    public func requestPrecisionPermission() async {}
}
