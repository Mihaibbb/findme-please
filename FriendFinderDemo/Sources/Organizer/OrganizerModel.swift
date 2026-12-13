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

        var described: [(name: String, place: Place?, meters: Int, side: String)] = states.indices.map { index in
            guard let place = nearest[index] else { return (OrganizerStrings.zoneNumber(index + 1), nil, 0, "") }
            guard placeUses[place.id, default: 0] > 1 else { return (OrganizerStrings.zoneNear(place.name), place, 0, "") }
            let centre = states[index].cell.center
            let meters = Int((Geo.distanceMeters(from: place.coordinate, to: centre) / 10).rounded() * 10)
            let side = direction(bearing: Geo.bearingDegrees(from: place.coordinate, to: centre))
            return (OrganizerStrings.zoneNear(place.name, meters: meters, side: side), place, meters, side)
        }
        // Still the same words: lead with the rank, so it reads as a list position, not a name.
        let names = described.map(\.name)
        let repeated = Set(names.filter { name in names.filter { $0 == name }.count > 1 })
        for index in described.indices where repeated.contains(described[index].name) {
            if let place = described[index].place {
                described[index].name = OrganizerStrings.zoneRanked(
                    rank: index + 1, placeName: place.name, meters: described[index].meters, side: described[index].side
                )
            }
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
            return OrganizerZone(id: state.cell, name: described[index].name, detail: detail, level: state.level, count: state.count)
        }
    }

    /// One of eight directions, so two zones beside the same place rarely read the same.
    private static func direction(bearing: Double) -> String {
        let sides = [
            OrganizerStrings.north, OrganizerStrings.northEast, OrganizerStrings.east, OrganizerStrings.southEast,
            OrganizerStrings.south, OrganizerStrings.southWest, OrganizerStrings.west, OrganizerStrings.northWest,
        ]
        let normalized = (bearing.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return sides[Int((normalized + 22.5) / 45) % 8]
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
    /// Whether our server answers, as far as the public API tells (`ServerReachability`): the
    /// latest call to it, a change of `status.internetReachable`, or a list of places that
    /// arrived since the last failure, whichever came last. Places and statistics need it;
    /// announcements do not. Any tab can bring it back: see `retryServer()`.
    var serverReachable: Bool { reachability.isReachable }
    private var reachability = ServerReachability(now: Date())

    var tab: OrganizerTab = .dashboard
    var draftText = ""
    /// The draft began as a template (`apply(_:)`), so its blanks must be filled before it is sent.
    /// Free text is never checked for blanks. Cleared with the draft.
    var draftIsFromTemplate = false
    var draftKind: AnnouncementKind = .information
    var draftValidity: AnnouncementValidity = .hour
    /// The offer template, while it is open: the composer then writes an offer instead of the
    /// draft text above, which stays as it was (`OrganizerOffer.swift`).
    var offerDraft: OfferDraft?
    /// When this phone sent the offers of the last hour (docs/DECISIONS.md 113: at most 4).
    var offerSendTimes: [Date]
    /// Changes when the cap lets one more offer go, so the send button follows without a tap.
    var offerClock = Date()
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
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    #if DEBUG
    /// Screenshots: every refresh after the first fails, as with an unreachable server.
    @ObservationIgnored var debugStatsFailAfterFirst = false
    #endif
    /// Set by a successful unlock until the status confirms it, so the tabs open at once.
    private var unlockPending = false

    init(finder: any FriendFinder, defaults: UserDefaults = .standard) {
        self.finder = finder
        self.defaults = defaults
        offerSendTimes = OrganizerOffer.storedSendTimes(in: defaults)
    }

    var isOrganizer: Bool { status.isOrganizer || unlockPending }

    /// Places can be added, changed and deleted: this build has a server and it answers.
    var canEditPlaces: Bool { status.venueAvailable && serverReachable }

    /// How an announcement leaves this phone now.
    enum AnnouncementRoute: Equatable {
        /// Over Bluetooth and through the server.
        case bluetoothAndServer
        /// The server is unreachable: only over Bluetooth.
        case bluetoothOnlyOffline
        /// This build has no server: only over Bluetooth.
        case bluetoothOnlyNoServer
    }

    var announcementRoute: AnnouncementRoute {
        if !status.venueAvailable { return .bluetoothOnlyNoServer }
        return serverReachable ? .bluetoothAndServer : .bluetoothOnlyOffline
    }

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
                    if !self.serverReachable { self.reachability.placesArrived(updatedAt: value.updatedAt) }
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
        // A change of the internet state is newer evidence than the latest statistics call.
        if !hasStatus || value.internetReachable != status.internetReachable {
            reachability.internetChanged(to: value.internetReachable, at: Date())
        }
        if status != value { status = value }
        hasStatus = true
    }

    // MARK: Unlock

    /// Tries `code`; the code is not kept anywhere.
    func unlock(code: String) async -> Bool {
        let finder = finder
        let unlocked = await Task.detached { finder.unlockOrganizer(code: code) }.value
        // The status usually confirms the unlock before this line runs; only bridge the gap.
        if unlocked && !status.isOrganizer { unlockPending = true }
        return unlocked
    }

    func lock() {
        finder.lockOrganizer()
        unlockPending = false
        stats = nil
        statsError = nil
        tab = .dashboard
        draftText = ""
        draftIsFromTemplate = false
        offerDraft = nil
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
            reachability.serverFailed(at: Date())
            return
        }
        #endif
        do {
            stats = try await finder.venueStats()
            statsError = nil
            reachability.serverAnswered()
        } catch {
            // Leaving the dashboard cancels a refresh; that is not a failure to show.
            if error is CancellationError || Task.isCancelled { return }
            let venueError = (error as? VenueError) ?? .unavailable
            statsError = venueError
            // A refusal for a locked organizer still came from the server.
            if venueError == .notOrganizer {
                reachability.serverAnswered()
            } else {
                reachability.serverFailed(at: Date())
            }
        }
    }

    /// Asks the server again, from whichever tab is open: the answer (or its absence) is what
    /// `serverReachable` follows, so a tab that was left read-only by one failed call can recover.
    func retryServer() async {
        await refreshStats()
    }

    // MARK: Places

    func savePlace(_ draft: PlaceDraft, id: String?) async throws {
        try await reportingReachability { _ = try await $0.savePlace(draft, id: id) }
    }

    func deletePlace(id: String) async throws {
        try await reportingReachability { try await $0.deletePlace(id: id) }
    }

    /// Runs a server call and keeps `serverReachable` in step with its outcome.
    private func reportingReachability(_ call: (any FriendFinder) async throws -> Void) async throws {
        do {
            try await call(finder)
            reachability.serverAnswered()
        } catch {
            if (error as? VenueError) == .unavailable { reachability.serverFailed(at: Date()) }
            throw error
        }
    }

    var busiestZones: [OrganizerZone] {
        OrganizerZone.busiest(crowd, places: places.places, me: myPosition)
    }

    // MARK: Announcements

    var draftRemaining: Int { AnnouncementBudget.remaining(offerDraft?.budgetText ?? draftText) }

    /// Not empty, within the byte budget, and, for a draft from a template, with no « blank » left
    /// to fill in (`OrganizerPresetText.maySend`). An offer also needs a line the phones can read
    /// and a send left under the cap of four an hour.
    var canSend: Bool {
        guard !isSending else { return false }
        if let offerDraft {
            return offerDraft.announcementText != nil && draftRemaining >= 0 && offerSendsLeft > 0
        }
        return OrganizerPresetText.maySend(draftText, fromTemplate: draftIsFromTemplate)
    }

    /// Sends the draft; clears it on success.
    func send() async {
        guard canSend else { return }
        isSending = true
        sendResult = nil
        defer { isSending = false }
        do {
            if let offerDraft, let text = offerDraft.announcementText {
                _ = try await finder.sendAnnouncement(text: text, kind: .information, validMinutes: offerDraft.minutes)
                recordOfferSent()
                // Ready for the next one: place, validity and group stay, the text goes.
                self.offerDraft?.text = ""
                sendResult = .sent
                return
            }
            _ = try await finder.sendAnnouncement(text: draftText, kind: draftKind, validMinutes: draftValidity.minutes)
            draftText = ""
            draftIsFromTemplate = false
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
