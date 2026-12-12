import Foundation

/// What one Bluetooth role reports to the link layer facade.
enum BLERoleEvent: Sendable {
    /// The link can now carry frames in both directions.
    case opened(LinkID)
    case closed(LinkID)
    /// Exactly one whole frame, from a link that is open.
    case received(Data, from: LinkID)
    case availabilityChanged(LinkLayerAvailability)
    /// A signal strength reading of an open link (central role only).
    case signal(LinkID, rssi: Int, at: Date)
}

/// One CoreBluetooth role: this phone as central, or this phone as peripheral.
///
/// Threading: every method and property is used on the Bluetooth queue the role
/// was created with, and `onEvent` is called on that queue. A role never calls
/// out synchronously to any other queue.
///
/// Link IDs: the central role names a link `c:<peripheral identifier>`, the
/// peripheral role `p:<central identifier>`, so IDs never collide across roles.
protocol BLERole: AnyObject {
    /// This phone's role on the links this object owns.
    var role: LinkRole { get }

    var onEvent: ((BLERoleEvent) -> Void)? { get set }

    /// Creates the CoreBluetooth manager if it does not exist yet (with its state
    /// restoration identifier on iOS) and begins scanning or advertising once the
    /// radio is powered on. Idempotent.
    func start()

    /// Closes every link (emitting `.closed` for each) and stops scanning or
    /// advertising. The manager object is kept, so `start()` works again.
    func stop()

    /// Queues one whole frame for one link. Returns false when the link is not
    /// open or the frame is larger than the link's write limit; the frame is then
    /// dropped and logged. There is no fragmentation.
    @discardableResult
    func send(_ frame: Data, to link: LinkID) -> Bool

    /// The links that are open right now.
    func linkInfos() -> [LinkInfo]

    var availability: LinkLayerAvailability { get }

    func appDidEnterBackground()
    func appDidBecomeActive()

    /// A frame was received or sent on any link of any role. The facade calls
    /// this on every role, so each role sees the phone's whole traffic: the
    /// central keeps scanning continuously during traffic, and both roles use
    /// a frame moving while backgrounded (the radio woke the app) to run the
    /// maintenance pass their suspended timer would have run.
    func noteTraffic()

    /// The links whose signal strength is read often. Only the central role reads any.
    func setSignalPriority(_ links: Set<LinkID>)
}

extension BLERole {
    func setSignalPriority(_ links: Set<LinkID>) {}
}
