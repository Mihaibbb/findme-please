import Foundation

// The seam under the mesh. The CoreBluetooth implementation lives elsewhere;
// tests use an in-memory network.

/// Identifies one link as this phone sees it. Two phones can share two links
/// (one per BLE role); each has its own `LinkID`.
struct LinkID: Hashable, Sendable, CustomStringConvertible {
    let rawValue: String

    var description: String { rawValue }
}

/// This phone's role on the link.
enum LinkRole: Sendable, Equatable {
    case central
    case peripheral
}

enum LinkTarget: Sendable, Equatable {
    case all
    case allExcept(Set<LinkID>)
    case only(LinkID)

    func includes(_ link: LinkID) -> Bool {
        switch self {
        case .all: return true
        case .allExcept(let excluded): return !excluded.contains(link)
        case .only(let only): return only == link
        }
    }
}

enum LinkLayerAvailability: Sendable, Equatable {
    case unknown
    case unsupported
    case unauthorized
    case poweredOff
    case ready
}

struct LinkInfo: Sendable, Equatable {
    let id: LinkID
    let role: LinkRole
    var rssi: Int?
    /// Largest frame the link accepts in one write or notification, when known.
    var writeLimit: Int?
}

enum LinkEvent: Sendable {
    /// The link can now carry frames in both directions.
    case opened(LinkID)
    case closed(LinkID)
    /// Exactly one whole frame.
    case received(Data, from: LinkID)
    case availabilityChanged(LinkLayerAvailability)
}

/// Moves whole frames between this phone and its direct neighbours.
///
/// Contract:
/// - `setEventHandler` is called once, before `start()`. Events arrive serially,
///   and `.received` for a link only arrives between its `.opened` and `.closed`.
/// - `send` never blocks waiting on the caller's queue: it enqueues and returns.
///   A frame larger than a link's write limit is dropped and logged by the link layer.
/// - `links()` and `availability` answer without waiting on the caller's queue.
protocol LinkLayer: AnyObject, Sendable {
    func setEventHandler(_ handler: @escaping @Sendable (LinkEvent) -> Void)
    func start()
    func stop()
    func send(_ frame: Data, to target: LinkTarget)
    func links() -> [LinkInfo]
    var availability: LinkLayerAvailability { get }
}
