import FriendFinderKit
import Foundation
import Observation

/// The three tabs of organizer mode.
enum OrganizerTab: String, Hashable, CaseIterable {
    case dashboard
    case places
    case announcements
}

/// How long an announcement stays shown, as offered in the composer.
enum AnnouncementValidity: Int, Hashable, CaseIterable, Identifiable {
    case halfHour = 30
    case hour = 60
    case threeHours = 180
    case twelveHours = 720

    var minutes: Int { rawValue }
    var id: Int { rawValue }
}

/// The 304-byte limit of an announcement, counted as the engine counts it: UTF-8 bytes of the
/// text trimmed of surrounding whitespace.
enum AnnouncementBudget {
    static let maximumBytes = 304

    static func bytes(_ text: String) -> Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).utf8.count
    }

    /// Negative when the text is too long.
    static func remaining(_ text: String) -> Int {
        maximumBytes - bytes(text)
    }
}

/// What the place editor sheet is open for.
enum PlaceEditorRequest: Identifiable, Equatable {
    case new
    case edit(Place)

    var id: String {
        switch self {
        case .new: "new"
        case let .edit(place): place.id
        }
    }
}

/// One of the busiest crowd cells, named without coordinates.
struct OrganizerZone: Identifiable, Equatable {
    let id: CrowdCell
    /// "zona de lângă Scena principală" or "zona 3".
    let name: String
    /// "la 220 m spre nord de tine", when my position is known and no place is near.
    let detail: String?
    let level: CrowdLevel
    let count: Int

    /// A place this close to a cell's centre names the zone, in meters beyond its radius.
    static let nearbyMarginMeters = 75.0

    /// The `limit` busiest cells, each named after the nearest place close enough, otherwise
    /// numbered by rank. When several zones lie near the same place, each of those names also
    /// says how far and on which side of the place the zone is; if that still repeats, the
    /// rank is added.
    static func busiest(_ crowd: CrowdSnapshot, places: [Place], me: Coordinate?, limit: Int = 5) -> [OrganizerZone] {
        let states = Array(crowd.cells.prefix(limit))
        let nearest: [Place?] = states.map { state in
            let centre = state.cell.center
            return places
                .map { (place: $0, meters: Geo.distanceMeters(from: centre, to: $0.coordinate)) }
                .filter { $0.meters <= Double($0.place.radiusMeters) + nearbyMarginMeters }
                .min { $0.meters < $1.meters }?
                .place
        }
        var placeUses: [String: Int] = [:]
        for place in nearest.compactMap({ $0 }) { placeUses[place.id, default: 0] += 1 }

        var names = states.indices.map { index -> String in
            guard let place = nearest[index] else { return OrganizerStrings.zoneNumber(index + 1) }
            guard placeUses[place.id, default: 0] > 1 else { return OrganizerStrings.zoneNear(place.name) }
            let centre = states[index].cell.center
            let meters = Int((Geo.distanceMeters(from: place.coordinate, to: centre) / 10).rounded() * 10)
            let side = direction(bearing: Geo.bearingDegrees(from: place.coordinate, to: centre))
            return OrganizerStrings.zoneNear(place.name, meters: meters, side: side)
        }
        let repeated = Set(names.filter { name in names.filter { $0 == name }.count > 1 })
        for index in names.indices where repeated.contains(names[index]) {
            names[index] = OrganizerStrings.zoneRanked(names[index], rank: index + 1)
        }

        return states.indices.map { index in
            let state = states[index]
            let detail: String? = nearest[index] == nil ? me.map { mine in
                let centre = state.cell.center
                let meters = Int((Geo.distanceMeters(from: mine, to: centre) / 10).rounded() * 10)
                return OrganizerStrings.zoneFromMe(
                    meters: meters,
                    direction: direction(bearing: Geo.bearingDegrees(from: mine, to: centre))
                )
            } : nil
            return OrganizerZone(id: state.cell, name: names[index], detail: detail, level: state.level, count: state.count)
        }
    }

    private static func direction(bearing: Double) -> String {
        switch (bearing + 45).truncatingRemainder(dividingBy: 360) {
        case ..<90: OrganizerStrings.north
        case ..<180: OrganizerStrings.east
        case ..<270: OrganizerStrings.south
        default: OrganizerStrings.west
        }
    }
}

/// Mirrors the package's streams for the organizer screens and forwards the organizer's
/// actions. Its stream tasks run between `start()` and `stop()`, called by
/// `OrganizerEntryView` when it appears and goes away.
@MainActor @Observable
final class OrganizerModel {
    private(set) var status = FriendFinderStatus()
    /// False until the first status arrives, so the unlock screen does not flash.
    private(set) var hasStatus = false
    private(set) var places = PlacesSnapshot.empty
    private(set) var crowd = CrowdSnapshot.empty
    private(set) var announcements: [Announcement] = []
    /// My latest position, to open the place editor's map around me. Never shown as text.
    private(set) var myPosition: Coordinate?

    /// The latest statistics that arrived; kept when a later refresh fails.
    private(set) var stats: VenueStats?
    /// Why the latest refresh failed; `nil` after a success.
    private(set) var statsError: VenueError?
    private(set) var isLoadingStats = false

    var tab: OrganizerTab = .dashboard
    var draftText = ""
    var draftKind: AnnouncementKind = .information
    var draftValidity: AnnouncementValidity = .hour
    var confirmsSend = false
    private(set) var isSending = false
    /// After a send: `nil` while composing, the Romanian result line afterwards.
    var sendResult: SendResult?
    var placeEditor: PlaceEditorRequest?

    enum SendResult: Equatable {
        case sent
        case failed(String)
    }

    @ObservationIgnored let finder: any FriendFinder
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    #if DEBUG
    /// Screenshots: every refresh after the first fails, as with an unreachable server.
    @ObservationIgnored var debugStatsFailAfterFirst = false
    #endif
    /// Set by a successful unlock until the status confirms it, so the tabs open at once.
    private var unlockPending = false

    init(finder: any FriendFinder) {
        self.finder = finder
    }

    var isOrganizer: Bool { status.isOrganizer || unlockPending }

    // MARK: Streams

    func start() {
        guard tasks.isEmpty else { return }
        tasks = [
            Task { [weak self, finder] in
                for await value in finder.status {
                    guard let self else { return }
                    self.receive(status: value)
                }
            },
            Task { [weak self, finder] in
                for await value in finder.places {
                    guard let self else { return }
                    if self.places != value { self.places = value }
                }
            },
            Task { [weak self, finder] in
                for await value in finder.crowd {
                    guard let self else { return }
                    if self.crowd != value { self.crowd = value }
                }
            },
            Task { [weak self, finder] in
                for await value in finder.announcements {
                    guard let self else { return }
                    if self.announcements != value { self.announcements = value }
                }
            },
            Task { [weak self, finder] in
                for await value in finder.me {
                    guard let self else { return }
                    if let coordinate = value.coordinate, self.myPosition != coordinate { self.myPosition = coordinate }
                }
            },
        ]
    }

    func stop() {
        for task in tasks { task.cancel() }
        tasks = []
    }

    private func receive(status value: FriendFinderStatus) {
        if value.isOrganizer { unlockPending = false }
        if status != value { status = value }
        hasStatus = true
    }

    // MARK: Unlock

    /// Tries `code`; the code is not kept anywhere.
    func unlock(code: String) async -> Bool {
        let finder = finder
        let unlocked = await Task.detached { finder.unlockOrganizer(code: code) }.value
        if unlocked { unlockPending = true }
        return unlocked
    }

    func lock() {
        finder.lockOrganizer()
        unlockPending = false
        stats = nil
        statsError = nil
        tab = .dashboard
        draftText = ""
        sendResult = nil
        placeEditor = nil
    }

    // MARK: Statistics

    /// Fetches the statistics once; keeps the last values when it fails.
    func refreshStats() async {
        guard isOrganizer, status.venueAvailable, !isLoadingStats else { return }
        isLoadingStats = true
        defer { isLoadingStats = false }
        #if DEBUG
        if debugStatsFailAfterFirst, stats != nil {
            statsError = .unavailable
            return
        }
        #endif
        do {
            stats = try await finder.venueStats()
            statsError = nil
        } catch {
            // Leaving the dashboard cancels a refresh; that is not a failure to show.
            if error is CancellationError || Task.isCancelled { return }
            statsError = (error as? VenueError) ?? .unavailable
        }
    }

    // MARK: Places

    func savePlace(_ draft: PlaceDraft, id: String?) async throws {
        _ = try await finder.savePlace(draft, id: id)
    }

    func deletePlace(id: String) async throws {
        try await finder.deletePlace(id: id)
    }

    var busiestZones: [OrganizerZone] {
        OrganizerZone.busiest(crowd, places: places.places, me: myPosition)
    }

    // MARK: Announcements

    var draftRemaining: Int { AnnouncementBudget.remaining(draftText) }

    var canSend: Bool {
        !isSending && AnnouncementBudget.bytes(draftText) > 0 && draftRemaining >= 0
    }

    /// Sends the draft; clears it on success.
    func send() async {
        guard canSend else { return }
        isSending = true
        sendResult = nil
        defer { isSending = false }
        do {
            _ = try await finder.sendAnnouncement(text: draftText, kind: draftKind, validMinutes: draftValidity.minutes)
            draftText = ""
            sendResult = .sent
        } catch {
            sendResult = .failed(Self.message(for: error))
        }
    }

    private static func message(for error: Error) -> String {
        switch error as? AnnouncementError {
        case .notOrganizer: OrganizerStrings.sendNotOrganizer
        case .emptyText: OrganizerStrings.sendEmpty
        case .textTooLong: OrganizerStrings.sendTooLong
        case .invalidDuration: OrganizerStrings.sendInvalidDuration
        case nil: OrganizerStrings.sendFailed
        }
    }
}
