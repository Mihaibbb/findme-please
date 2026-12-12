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
    var events: AsyncStream<FriendFinderEvent> { get }

    /// Permissions, connectivity and group status. A new stream on each access.
    var status: AsyncStream<FriendFinderStatus> { get }

    /// Technical details for a debug screen. A new stream on each access.
    var diagnostics: AsyncStream<Diagnostics> { get }

    /// Sends a ping to one friend.
    func ping(_ friend: FriendID) async

    /// Turns position sharing on or off.
    ///
    /// `setSharing(false, until: t)` pauses and resumes at `t`; `setSharing(true, until: t)`
    /// shares and pauses at `t`. The setting, `until` included, survives a relaunch.
    /// - Parameters:
    ///   - on: `false` pauses sharing.
    ///   - until: When sharing flips back to the opposite state; `nil` means until changed.
    func setSharing(_ on: Bool, until: Date?)

    /// Sets a meeting point for the group.
    /// Not implemented in the demo; calling it does nothing.
    func setMeetingPoint(_ point: Coordinate)

    /// Sends an SOS to the group.
    /// Not implemented in the demo; calling it does nothing.
    func sendSOS() async
}
