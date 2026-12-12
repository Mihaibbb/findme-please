import Foundation

/// Every number `VenueSync` uses.
struct VenueSyncConfig: Sendable, Equatable {
    /// Seconds between place fetches while started (the first is at once).
    var placesInterval: TimeInterval = 60
    /// Seconds between announcement fetches while started (the first is at once).
    var announcementsInterval: TimeInterval = 30
    /// Seconds between attempts to upload an announcement that failed.
    var uploadRetryInterval: TimeInterval = 20
    /// Seconds after it was handed over that a failing upload is dropped.
    var uploadGiveUpAfter: TimeInterval = 300
    /// Announcements waiting to be uploaded at most; the oldest is dropped beyond.
    var maxPendingUploads = 16
    /// A polling or upload call not answered within this many seconds counts as failed.
    var requestTimeout: TimeInterval = 20
    /// A timed-out call keeps its slot (so calls of one kind never overlap) until it returns,
    /// or at most this many more seconds.
    var drainTimeout: TimeInterval = 20

    static let standard = VenueSyncConfig()
}
