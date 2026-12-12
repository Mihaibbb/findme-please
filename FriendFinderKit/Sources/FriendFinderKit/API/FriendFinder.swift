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
    /// arrived yet). Events are not replayed to a stream opened later.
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
    func setCrowdSharing(_ on: Bool)

    /// Sets a meeting point for the group.
    /// Out of scope for the demo: not implemented, and calling it does nothing.
    func setMeetingPoint(_ point: Coordinate)

    /// Sends an SOS to the group.
    /// Out of scope for the demo: not implemented, and calling it does nothing.
    func sendSOS() async
}
