import FriendFinderKit
import Foundation
import Observation
import SwiftUI

/// A failed start, as far as the thrown error tells.
enum StartFailure: Equatable {
    /// Bluetooth or location was refused; Settings can fix it.
    case permission
    case other

    init(_ error: Error) {
        switch error as? FriendFinderError {
        case .bluetoothUnauthorized, .locationUnauthorized: self = .permission
        default: self = .other
        }
    }
}

/// How long a pause lasts, as offered in the pause menu.
enum PauseDuration: CaseIterable {
    case quarterHour
    case hour
    case untilResumed

    /// When sharing flips back on; `nil` for `untilResumed`.
    func end(from now: Date) -> Date? {
        switch self {
        case .quarterHour: now.addingTimeInterval(15 * 60)
        case .hour: now.addingTimeInterval(60 * 60)
        case .untilResumed: nil
        }
    }
}

/// The two ways the main screen shows friends.
enum MapViewKind: Hashable, CaseIterable {
    /// Apple Maps; needs the internet to load.
    case map
    /// Distance rings around me; needs no map data.
    case radar
}


/// What is selected on the map, the radar or the panel: one friend or one place, never both.
enum MapSelection: Hashable {
    case friend(FriendID)
    /// A place, by `Place.id`.
    case place(String)
}

/// What a compass screen points at.
enum CompassTarget: Hashable {
    case friend(FriendID)
    /// A place, by `Place.id`.
    case place(String)
    /// The group's meeting point.
    case meetingPoint
}

/// The four tabs at the bottom of the screen.
enum AppTab: Hashable {
    case map
    case friends
    case announcements
    case profile
}

/// The two pages of the Anunțuri tab, chosen with the switch at its top.
enum AnnouncementsPage: Hashable {
    case list
    case programme
}

/// The two lists of the bottom panel.
enum PanelSegment: Hashable {
    case people
    case places
}

/// My heading, kept apart from my position: it changes several times a second while the person
/// turns, and only the few views that draw a direction should redraw for it.
@MainActor @Observable
final class HeadingState {
    /// Degrees clockwise from north; `nil` when the phone gives none.
    var degrees: Double?

    init(degrees: Double? = nil) {
        self.degrees = degrees
    }
}

/// Mirrors the package's streams for SwiftUI and forwards user intents. No logic of its own.
@MainActor @Observable
final class AppModel {
    private(set) var friends: [FriendState] = []
    /// My position. `headingDegrees` is always `nil` here: the heading is in `heading`, so a turn
    /// does not redraw every marker.
    private(set) var me = SelfState()
    private(set) var status = FriendFinderStatus()
    private(set) var diagnostics = Diagnostics()
    /// Ultra-wideband ranging toward the friend whose compass is open.
    private(set) var precision: PrecisionState = .idle
    /// The friend whose compass is open; observed, because the Live Activity follows it.
    private var compassFriend: FriendID?
    @ObservationIgnored private var positionSmoother = PositionSmoother()
    @ObservationIgnored private var rawFriends: [FriendState] = []
    @ObservationIgnored private var rawMyCoordinate: Coordinate?
    private static let myTrackKey = UInt64.max
    @ObservationIgnored private var precisionTarget: FriendID?
    @ObservationIgnored private var lastPrecisionStart = Date.distantPast
    /// Seconds to wait before the next attempt; grows while attempts fail, resets on a measurement.
    @ObservationIgnored private var precisionBackoff = 4.0
    /// The latest ultra-wideband measurement, smoothed, with the time it arrived.
    private(set) var preciseSample: PreciseSample?
    /// The same distance, rounded, for the map, the list and the card.
    private(set) var mapPrecise: MapPrecise?
    /// The crowd layer around me.
    private(set) var crowd = CrowdSnapshot.empty
    /// The organizer's places, busiest first.
    private(set) var venue = PlacesSnapshot.empty
    /// Romanian message for the last failed action, if any.
    var errorMessage: String?
    /// Why the last start the user asked for failed, if it did. Shown once, as an alert.
    var startFailure: StartFailure?
    /// True while `start()` runs, including while the system permission prompts are up.
    private(set) var isStarting = false
    /// The QR screen is open, on this half; `nil` when it is closed. The invite text itself is
    /// not kept here: the screen reads `currentInvitePayload` when it draws the code.
    var shownQR: QRMode? {
        didSet { coversChanged() }
    }
    /// Compasses the main screen has pushed on its navigation stack; a ping opens one here.
    var path: [CompassTarget] = [] {
        didSet { coversChanged() }
    }
    /// True once the person has finished the permissions screen. UI state only.
    private(set) var permissionsCompleted: Bool
    /// The tab in front. Asking for a compass, a friend on the map or the announcements switches
    /// it, so a notification lands on the right page.
    var selectedTab: AppTab = .map
    /// The page of the Anunțuri tab in front: the person's choice with the switch. Only a tap on
    /// the banner of a programme change opens the tab on the programme (`openAnnouncements(page:)`);
    /// a change that arrives, or a notification that is tapped, does not move the person to it.
    var announcementsPage: AnnouncementsPage = .list
    /// The diagnostics sheet is open. Kept here, not in the views, so that opening a compass
    /// from a ping can close it.
    var showsDiagnostics = false {
        didSet { coversChanged() }
    }
    /// The organizer's panel (or the code entry, while locked) and the announcement composer.
    var showsOrganizer = false {
        didSet { coversChanged() }
    }
    var showsOrganizerComposer = false {
        didSet { coversChanged() }
    }
    /// The "prin apropiere" sheet is open (`openNearbyPairing(_:)`).
    var showsNearbyPairing = false {
        didSet { coversChanged() }
    }
    /// Set only by `offerCrowdConsentIfNeeded()`, `openCrowdConsent()` and the card's answers, so
    /// the card never asks to appear while another sheet is up.
    private(set) var showsCrowdConsent = false
    /// This phone created the group it is in (it did not join). UI state only: it decides who is
    /// told to show the code when the list is empty.
    private(set) var isGroupCreator: Bool
    /// The location hint was dismissed. Lasts until the app is launched again.
    var locationHintDismissed = false
    /// A short confirmation shown over the current screen, for example after joining a group.
    private(set) var notice: String?
    /// The friend or place selected on the map, the radar or the panel. Survives a visit to the
    /// compass. Change it with `select(_:)`, which also asks the map to frame it again.
    private(set) var selection: MapSelection?
    /// Grows with every `select(_:)` of something, also of what is already selected, so the map
    /// frames it again after the person moved away.
    private(set) var selectionRequest = 0
    /// Map or radar as the person chose with the switch; `nil` until they touch it, and then the
    /// app decides. Not saved: a relaunch lets the app decide again.
    var chosenView: MapViewKind?
    /// The bottom panel shows every row instead of the first two.
    var panelExpanded = false
    /// Which list the bottom panel shows.
    var panelSegment: PanelSegment = .people
    /// The line that explains the radar was shown. Lasts until the app is launched again.
    var offlineRadarNoteSeen = false
    /// The internet worked at least once since launch. Until then a missing internet means
    /// "not confirmed yet", not "lost".
    private(set) var hasSeenInternet = false
    /// The engine has run for `internetGraceSeconds` and the internet was never seen: not just
    /// unconfirmed but not there, as on a phone started with no internet at all.
    private(set) var internetGaveUp = false
    @ObservationIgnored private var internetWatch: Task<Void, Never>?
    /// The engine confirms reachability at its first successful publish, about 20 s after start.
    private static let internetGraceSeconds = 30.0
    /// The crowd layer is drawn on the map and the radar. Saved.
    var showsCrowdLayer: Bool {
        didSet { defaults.set(showsCrowdLayer, forKey: Self.crowdLayerKey) }
    }
    /// The crowd consent card was shown once, whatever the answer. Saved.
    private(set) var crowdConsentAsked: Bool

    /// Received and sent pings, and the notifications around them.
    @ObservationIgnored let pings: PingCenter
    /// Organizer announcements: banner, notification, list.
    @ObservationIgnored let announcements: AnnouncementCenter
    /// "Te caută" and "a văzut": the search this person makes and the searches for them.
    @ObservationIgnored let seeks: SeekCenter
    /// "Ne vedem aici": the group's meeting point.
    @ObservationIgnored let meeting: MeetingCenter
    /// Joining a group by bringing two phones together: the steps of the sheet.
    @ObservationIgnored let nearby: NearbyPairingCenter
    /// My heading, observed only by the views that draw a direction.
    @ObservationIgnored let heading = HeadingState()
    /// The Live Activity for the selected friend: lock screen and Dynamic Island.
    @ObservationIgnored let liveSearch: FriendSearchActivity
    @ObservationIgnored let finder: any FriendFinder
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var streamTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    /// The pending offer of the consent card; at most one at a time.
    @ObservationIgnored private var consentOfferTask: Task<Void, Never>?

    private static let permissionsCompletedKey = "ff.permissionsCompleted"
    private static let groupCreatorKey = "ff.groupCreator"
    private static let crowdLayerKey = "ff.showsCrowdLayer"
    private static let crowdConsentAskedKey = "ff.crowdConsentAsked"
    @ObservationIgnored private var askedNotificationsAtFriends = false

    init(finder: any FriendFinder, defaults: UserDefaults = .standard) {
        self.finder = finder
        self.defaults = defaults
        permissionsCompleted = defaults.bool(forKey: Self.permissionsCompletedKey)
        isGroupCreator = defaults.bool(forKey: Self.groupCreatorKey)
        showsCrowdLayer = defaults.object(forKey: Self.crowdLayerKey) as? Bool ?? true
        crowdConsentAsked = defaults.bool(forKey: Self.crowdConsentAskedKey)
        pings = PingCenter(finder: finder, defaults: defaults)
        announcements = AnnouncementCenter(finder: finder, defaults: defaults)
        seeks = SeekCenter(finder: finder, defaults: defaults)
        meeting = MeetingCenter(finder: finder)
        liveSearch = FriendSearchActivity(defaults: defaults)
        nearby = NearbyPairingCenter(finder: finder)
        if permissionsCompleted {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.askForPrecisionPermissionOnce()
            }
        }
        // Each stream is opened once, here, and read for the life of the app.
        streamTasks = [
            Task { [weak self, finder] in
                for await value in finder.friends { self?.receive(friends: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.me { self?.receive(me: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.status { self?.receive(status: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.diagnostics { self?.diagnostics = value }
            },
            Task { [weak self, finder] in
                for await value in finder.precision { self?.receive(precision: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.crowd { self?.receive(crowd: value) }
            },
            Task { [weak self, finder] in
                for await value in finder.places { self?.receive(places: value) }
            },
        ]
        pings.friendName = { [weak self] id in
            self?.friends.first { $0.id == id }?.name
        }
        pings.openFriend = { [weak self] id in self?.openCompass(id) }
        pings.openAnnouncements = { [weak self] in self?.openAnnouncements() }
        announcements.isAvailable = { [weak self] in self?.status.announcementsAvailable ?? false }
        wireSeeks()
        wireMeeting()
        liveSearch.attach(to: self)
        nearby.didJoinGroup = { [weak self] in self?.joinedByProximity() }
        nearby.closeToMap = { [weak self] in
            self?.showsNearbyPairing = false
            self?.selectedTab = .map
        }
    }

    /// What the main screen shows: the person's choice once they made one, otherwise the map,
    /// and the radar once the internet worked in this launch and was then lost, or never showed
    /// up within the grace time after the engine started.
    var mapView: MapViewKind {
        chosenView ?? ((hasSeenInternet || internetGaveUp) && !status.internetReachable ? .radar : .map)
    }

    /// The selected friend, if a friend is selected.
    var selectedFriend: FriendID? {
        if case let .friend(id) = selection { return id }
        return nil
    }

    /// The friend the person is looking for right now: the open compass, otherwise the selection.
    /// Never the automatic ultra-wideband target, which nobody asked for: the Live Activity and
    /// the ranging priority both follow this.
    var searchTarget: FriendID? { compassFriend ?? selectedFriend }

    /// The selected place's id, if a place is selected.
    var selectedPlaceID: String? {
        if case let .place(id) = selection { return id }
        return nil
    }

    /// The selected place, while it is still listed.
    var selectedPlace: Place? {
        guard let id = selectedPlaceID else { return nil }
        return venue.places.first { $0.id == id }
    }

    /// Places come from the backend; without one, the app says nothing about them.
    var placesAvailable: Bool { status.venueAvailable }

    /// The crowd layer is on offer and the person has not hidden it.
    var drawsCrowdLayer: Bool { status.crowdAvailable && showsCrowdLayer }

    /// Selects a friend or a place, or clears the selection with `nil`. Selecting asks the map
    /// to frame it, also when it was already selected, and brings the map tab to the front.
    func select(_ new: MapSelection?) {
        meeting.selectionCleared()
        selection = new
        if new != nil {
            selectionRequest &+= 1
            selectedTab = .map
        }
    }

    /// A friend's name from the list, or the last one known for a friend who left it.
    func friendName(_ id: FriendID) -> String? {
        if let name = friends.first(where: { $0.id == id })?.name, !name.isEmpty { return name }
        return pings.lastKnownName(id)
    }

    private func receive(friends value: [FriendState]) {
        defer { updatePrecision() }
        guard value != rawFriends else { return }
        rawFriends = value
        // Steady positions instead of raw fixes, and a glide to the new place instead of a jump.
        let now = Date()
        let steady = value.map { friend -> FriendState in
            guard !friend.isPaused,
                  let shown = positionSmoother.smooth(key: friend.id.rawValue, fix: friend.coordinate, accuracy: friend.accuracyMeters, now: now),
                  shown != friend.coordinate else { return friend }
            return FriendState(
                id: friend.id, name: friend.name, coordinate: shown, updatedAt: friend.updatedAt, source: friend.source,
                battery: friend.battery, accuracyMeters: friend.accuracyMeters, isPaused: friend.isPaused,
                proximity: friend.proximity, isHeardDirectly: friend.isHeardDirectly
            )
        }
        positionSmoother.forget(except: Set(value.map(\.id.rawValue)).union([Self.myTrackKey]))
        withAnimation(.easeInOut(duration: 0.9)) { friends = steady }
        pings.remember(value)
        if let selected = selectedFriend, !value.contains(where: { $0.id == selected }), path.isEmpty {
            selection = nil
        }
    }

    /// `me` carries the best position: the borrowed one while the engine borrows from a friend
    /// (`positionSource`, `borrowedCoordinate` hold the same smoothed point), else the own fix.
    private func receive(me value: SelfState) {
        defer { updatePrecision() }
        let best = value.bestCoordinate
        let accuracy = value.bestAccuracyMeters
        if best != rawMyCoordinate || accuracy != me.accuracyMeters || value.positionSource != me.positionSource {
            rawMyCoordinate = best
            let shown = positionSmoother.smooth(key: Self.myTrackKey, fix: best, accuracy: accuracy, now: Date())
            withAnimation(.easeInOut(duration: 0.9)) {
                me = SelfState(
                    coordinate: shown, accuracyMeters: accuracy, updatedAt: value.updatedAt,
                    positionSource: value.positionSource,
                    borrowedCoordinate: value.isBorrowed ? shown : nil,
                    borrowedAccuracyMeters: value.isBorrowed ? accuracy : nil
                )
            }
        }
        if heading.degrees != value.headingDegrees { heading.degrees = value.headingDegrees }
    }

    /// "poziție aproximativă, de la Ana" while the position on the map is a friend's, else nil.
    var myPositionNote: String? {
        guard case .borrowed(let donor) = me.positionSource else { return nil }
        return Strings.borrowedPositionNote(from: friendName(donor))
    }

    private func receive(status value: FriendFinderStatus) {
        status = value
        updateInternetWatch(value)
        announcements.availabilityChanged()
        offerCrowdConsentIfNeeded()
    }

    /// Keeps `hasSeenInternet` and `internetGaveUp`. One timer at most, only while the engine runs
    /// and the internet has not been seen; seeing it later clears the give-up.
    private func updateInternetWatch(_ value: FriendFinderStatus) {
        if value.internetReachable {
            hasSeenInternet = true
            internetGaveUp = false
            internetWatch?.cancel()
            internetWatch = nil
            return
        }
        guard value.isRunning else {
            internetWatch?.cancel()
            internetWatch = nil
            internetGaveUp = false
            return
        }
        guard !hasSeenInternet, !internetGaveUp, internetWatch == nil else { return }
        internetWatch = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.internetGraceSeconds))
            guard !Task.isCancelled, let self else { return }
            internetGaveUp = true
            internetWatch = nil
        }
    }

    private func receive(crowd value: CrowdSnapshot) {
        guard value != crowd else { return }
        crowd = value
    }

    private func receive(places value: PlacesSnapshot) {
        guard value != venue else { return }
        venue = value
        if let id = selectedPlaceID, !value.places.contains(where: { $0.id == id }), path.isEmpty {
            selection = nil
        }
    }

    /// Called at launch: if a group was restored, start the transports again.
    func resumeIfInGroup() {
        if finder.currentInvite() != nil { start() }
    }

    /// Called when the app comes to the foreground: a user who fixed a permission or Bluetooth
    /// in Settings should not have to restart. Silent on failure, because the banner already
    /// explains what is wrong.
    func retryStartIfNeeded() {
        guard finder.currentInvite() != nil, !status.isRunning else { return }
        start(reportsFailure: false)
    }

    /// Called when the app comes to the foreground.
    func appBecameActive() {
        retryStartIfNeeded()
        pings.appBecameActive()
    }

    /// Starts the engine. Does nothing while an earlier start is still in flight.
    func start(reportsFailure: Bool = true) {
        guard !isStarting else { return }
        Task { await performStart(reportsFailure: reportsFailure) }
    }

    private func performStart(reportsFailure: Bool) async {
        guard !isStarting else { return }
        isStarting = true
        do {
            try await finder.start()
            startFailure = nil
        } catch {
            if reportsFailure { startFailure = StartFailure(error) }
        }
        isStarting = false
    }

    /// The "Continuă" button of the permissions screen: starts the engine, which makes the
    /// system ask for Bluetooth and location, then asks for notifications. One prompt at a time.
    func requestPermissions() {
        Task {
            await performStart(reportsFailure: false)
            await pings.requestAuthorization()
        }
    }

    /// For a person who was already in a group before the permissions screen existed: asks for
    /// notifications once, when the friends screen first appears. Waits for a start in flight,
    /// so two system prompts are never up together.
    func requestNotificationsIfNeeded() async {
        guard !permissionsCompleted, !askedNotificationsAtFriends else { return }
        await pings.refreshPermission()
        guard pings.notificationPermission == .notDetermined else { return }
        while isStarting {
            try? await Task.sleep(for: .milliseconds(500))
            if Task.isCancelled { return }
        }
        askedNotificationsAtFriends = true
        await pings.requestAuthorization()
    }

    func completePermissions() {
        permissionsCompleted = true
        askForPrecisionPermissionOnce()
        defaults.set(true, forKey: Self.permissionsCompletedKey)
    }

    /// Closes whatever covers the main screen, so a compass or a list opened from a
    /// notification is in view.
    private func closeCovers() {
        shownQR = nil
        showsDiagnostics = false
        showsOrganizer = false
        showsOrganizerComposer = false
        showsNearbyPairing = false
        pings.dismissBanner()
    }

    /// Opens a friend's compass from the main screen, whatever is on the stack now.
    func openCompass(_ id: FriendID) {
        guard status.group != nil else { return }
        closeCovers()
        selectedTab = .map
        // Coming back from the compass leaves this friend selected on the map.
        select(.friend(id))
        panelExpanded = false
        path = [.friend(id)]
    }

    /// Opens the compass toward a place.
    func openPlaceCompass(_ id: String) {
        guard status.group != nil else { return }
        selectedTab = .map
        select(.place(id))
        panelExpanded = false
        path = [.place(id)]
    }

    /// Brings the announcements tab to the front, for example from a notification, on `page`.
    func openAnnouncements(page: AnnouncementsPage = .list) {
        guard status.announcementsAvailable, status.group != nil else { return }
        closeCovers()
        path = []
        announcementsPage = page
        selectedTab = .announcements
    }

    func pauseSharing(_ duration: PauseDuration) {
        finder.setSharing(false, until: duration.end(from: Date()))
    }

    func resumeSharing() {
        finder.setSharing(true, until: nil)
    }

    // MARK: Covers

    /// FindMe is in front of the host app's own screens. Always true outside a host; the host's
    /// wrapper (`FindMeRootView`) clears it while another host tab is in front, so an
    /// announcement then gets its system banner (see `isAnnouncementBannerInFront`).
    var isHostShowingFindMe = true

    /// A sheet is up over the tabs (the group code, diagnostics, the organizer screens). The
    /// consent card waits for it to close: only one sheet can be presented at a time, and a
    /// second one asked for meanwhile is dropped.
    var hasCover: Bool {
        shownQR != nil || showsDiagnostics || showsOrganizer || showsOrganizerComposer || showsNearbyPairing
    }

    /// What the person sees already shows an arriving announcement: the map, with its banner and
    /// no compass over it, or the announcements list. A sheet covers both. (The programme page is
    /// a page of the Anunțuri tab, not a sheet: it is no cover and never needs to be counted here.) Then an announcement
    /// needs no system banner too.
    var isAnnouncementBannerInFront: Bool {
        guard isHostShowingFindMe, status.group != nil, status.announcementsAvailable, !hasCover, !showsCrowdConsent else { return false }
        switch selectedTab {
        case .map: return path.isEmpty
        // The programme page shows programme changes only; any other announcement still needs
        // its system banner there.
        case .announcements: return announcementsPage == .list
        case .friends, .profile: return false
        }
    }

    private func coversChanged() {
        if !hasCover { offerCrowdConsentIfNeeded() }
    }

    // MARK: Crowd consent

    /// How long the consent card waits after the last sheet closed, so that sheet has finished
    /// leaving the screen before the card asks to come up.
    private static let consentOfferDelay: Duration = .seconds(1)

    /// The card has not been shown yet and has something to offer.
    private var wantsCrowdConsentOffer: Bool {
        !crowdConsentAsked && status.crowdAvailable && status.group != nil && !status.isCrowdSharing
            && permissionsCompleted && !showsCrowdConsent && path.isEmpty
    }

    /// Shows the consent card once, after the person is in a group, when the crowd service is
    /// there and the person has not turned reporting on already, and only once no other sheet is
    /// up and no compass is open. Called again whenever a sheet closes or the compass is left, so
    /// the person who created a group sees the card after closing the group code.
    func offerCrowdConsentIfNeeded() {
        guard wantsCrowdConsentOffer, !hasCover, consentOfferTask == nil else { return }
        consentOfferTask = Task { [weak self] in
            try? await Task.sleep(for: Self.consentOfferDelay)
            guard let self, !Task.isCancelled else { return }
            self.consentOfferTask = nil
            // Checked again: a sheet may have opened meanwhile; its closing offers the card again.
            guard self.wantsCrowdConsentOffer, !self.hasCover else { return }
            self.showsCrowdConsent = true
        }
    }

    /// The menu row: shows the card now. If a failed presentation left the flag on, it is
    /// cleared first, so the row always works.
    func openCrowdConsent() {
        consentOfferTask?.cancel()
        consentOfferTask = nil
        guard showsCrowdConsent else {
            showsCrowdConsent = true
            return
        }
        showsCrowdConsent = false
        consentOfferTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            self.consentOfferTask = nil
            self.showsCrowdConsent = true
        }
    }

    /// The answer of the consent card. Either way the card is not offered again by itself.
    func answerCrowdConsent(share: Bool) {
        finder.setCrowdSharing(share)
        markCrowdConsentAsked()
        showsCrowdConsent = false
    }

    /// Closes the consent card without changing anything.
    func closeCrowdConsent() {
        markCrowdConsentAsked()
        showsCrowdConsent = false
    }

    private func markCrowdConsentAsked() {
        crowdConsentAsked = true
        defaults.set(true, forKey: Self.crowdConsentAskedKey)
    }

    /// Shows `text` for a few seconds.
    func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func setName(_ name: String) {
        finder.setDisplayName(name)
    }

    func createGroup() {
        _ = finder.createGroup()
        shownQR = .myCode
        setGroupCreator(true)
        start()
    }

    /// Joins the group of a scanned code, replacing the current one if there is one (the QR
    /// screen asks first). Returns whether it joined; when not, `errorMessage` says why.
    @discardableResult
    func join(qrText: String) -> Bool {
        do {
            let invite = try GroupInvite(qrPayload: qrText)
            let replaced = status.group != nil
            try finder.join(invite)
            setGroupCreator(false)
            if replaced {
                selection = nil
                panelExpanded = false
                path = []
            }
            showNotice(Strings.joinedGroup(inviter: invite.inviterName))
            start()
            return true
        } catch FriendFinderError.invalidInvite {
            errorMessage = Strings.invalidInvite
        } catch {
            errorMessage = Strings.joinFailed
        }
        return false
    }

    /// The QR text of the current group's invite, `nil` in no group. For drawing the code only:
    /// do not store it, log it or put it on the pasteboard.
    var currentInvitePayload: String? {
        status.group == nil ? nil : finder.currentInvite()?.qrPayload
    }

    /// Opens the QR screen on "Codul meu" in a group, on "Scanează" when this phone is in none.
    func showGroupCode() {
        shownQR = status.group == nil ? .scan : .myCode
    }

    /// Opens "Adaugă prin apropiere" (`.inviter`, in a group) or "Intră prin apropiere" (`.joiner`).
    /// A joiner who is in a group is asked before anything starts.
    func openNearbyPairing(_ role: PairingRole) {
        guard status.pairingAvailable, role == .joiner || status.group != nil else { return }
        nearby.open(role, asksToLeaveGroup: role == .joiner && status.group != nil)
        showsNearbyPairing = true
    }

    /// The finder joined a group through the "prin apropiere" sheet: the same bookkeeping as after
    /// a scanned code, minus the notice (the sheet says it).
    func joinedByProximity() {
        setGroupCreator(false)
        selection = nil
        panelExpanded = false
        path = []
        start()
    }

    func leaveGroup() {
        finder.leaveGroup()
        setGroupCreator(false)
        shownQR = nil
        showsNearbyPairing = false
        showsDiagnostics = false
        showsOrganizer = false
        showsOrganizerComposer = false
        selectedTab = .map
        consentOfferTask?.cancel()
        consentOfferTask = nil
        showsCrowdConsent = false
        selection = nil
        panelExpanded = false
        path = []
    }

    private func setGroupCreator(_ value: Bool) {
        isGroupCreator = value
        defaults.set(value, forKey: Self.groupCreatorKey)
    }

    // MARK: Organizer switch

    /// The Profil switch "Mod organizator" turned on. Already unlocked: nothing to do. With a
    /// throwaway demo code in the build, unlocks with it; if that fails, or without one, opens
    /// the code entry. The code is not kept here.
    func turnOrganizerOn() {
        guard !status.isOrganizer else { return }
        guard status.announcementsAvailable, let code = Composition.demoOrganizerCode() else {
            showsOrganizer = true
            return
        }
        let finder = finder
        Task { [weak self] in
            // Deriving the key takes a moment; off the main actor, as the entry screen does.
            let unlocked = await Task.detached { finder.unlockOrganizer(code: code) }.value
            if !unlocked { self?.showsOrganizer = true }
        }
    }

    /// The switch turned off, after the question: leaves organizer mode and the package forgets
    /// the code on this phone.
    func turnOrganizerOff() {
        showsOrganizer = false
        showsOrganizerComposer = false
        finder.lockOrganizer()
    }

    // MARK: Precision finding

    /// Starts ultra-wideband ranging toward a friend; a no-op on a phone without the hardware.
    func startPrecision(_ friend: FriendID) {
        guard finder.isPrecisionSupported else { return }
        Task { [finder] in await finder.startPrecisionFinding(friend) }
    }

    /// The friend whose compass is open; with the map selection it decides who to range toward.
    func setCompassFriend(_ friend: FriendID?) {
        compassFriend = friend
        updatePrecision()
    }

    /// Brings up the system's Nearby Interaction question once, right after the other
    /// permissions, so that precise ranging can take over by itself later.
    func askForPrecisionPermissionOnce() {
        guard finder.isPrecisionSupported, !defaults.bool(forKey: Self.precisionAskedKey) else { return }
        defaults.set(true, forKey: Self.precisionAskedKey)
        Task { [finder] in await finder.requestPrecisionPermission() }
    }

    /// Keeps the newest ultra-wideband measurement, lightly smoothed so the number does not
    /// jitter, and drops it as soon as ranging is no longer running.
    private func receive(precision value: PrecisionState) {
        precision = value
        guard value.availability == .ranging, let friend = value.friend, let reading = value.reading,
              let distance = reading.distanceMeters, distance.isFinite, distance >= 0 else {
            if value.availability != .ranging { preciseSample = nil; mapPrecise = nil }
            return
        }
        let now = Date()
        var smoothed = distance
        var direction = reading.directionDegrees
        if let last = preciseSample, last.friend == friend, now.timeIntervalSince(last.at) < 1.5 {
            smoothed = last.range.distanceMeters * 0.5 + distance * 0.5
            if let from = last.range.relativeDirectionDegrees, let to = reading.directionDegrees {
                // The shortest way round, so 350° to 10° does not swing through 180°.
                let turn = (to - from + 540).truncatingRemainder(dividingBy: 360) - 180
                direction = (from + turn * 0.5 + 360).truncatingRemainder(dividingBy: 360)
            }
        }
        preciseSample = PreciseSample(
            friend: friend, range: PreciseRange(distanceMeters: smoothed, relativeDirectionDegrees: direction), at: now
        )
        precisionBackoff = 4
        // Half-metre steps close by, whole metres farther: the map redraws only on a real change.
        let step = smoothed < 10 ? 0.5 : 1.0
        let rounded = MapPrecise(friend: friend, meters: (smoothed / step).rounded() * step, at: now)
        if mapPrecise != rounded || now.timeIntervalSince(mapPrecise?.at ?? .distantPast) > 2 { mapPrecise = rounded }
    }

    /// Who to range toward, and when. GPS is always there underneath; ultra-wideband is added
    /// when it can plausibly work and taken away only when it clearly cannot:
    /// - try when the friend is within reach by GPS, counting both GPS errors, or is heard
    ///   directly over Bluetooth, or has no GPS position at all;
    /// - once trying, keep trying out to a larger distance, so a GPS jump does not flip it off;
    /// - never stop while measurements are arriving;
    /// - after a failed attempt wait longer before the next one (4 s, 8 s, 16 s, 30 s).
    private func updatePrecision() {
        guard finder.isPrecisionSupported else { return }
        let target = searchTarget ?? automaticPrecisionTarget()
        guard let target, let friend = friends.first(where: { $0.id == target }), !friend.isPaused else {
            if precisionTarget != nil { precisionTarget = nil; preciseSample = nil; mapPrecise = nil; stopPrecision() }
            return
        }
        let now = Date()
        let measuring = preciseSample.map { $0.friend == target && now.timeIntervalSince($0.at) < 3 } ?? false
        var near = true
        if let mine = me.coordinate, let theirs = friend.coordinate {
            let slack = (me.accuracyMeters ?? 30) + (friend.accuracyMeters ?? 30)
            let limit = precisionTarget == target ? Self.precisionKeepMeters : Self.precisionRangeMeters
            near = Geo.distanceMeters(from: mine, to: theirs) - slack <= limit
        }
        if friend.source == .bluetooth || measuring { near = true }
        guard near else {
            if precisionTarget != nil { precisionTarget = nil; preciseSample = nil; stopPrecision() }
            return
        }
        var running = false
        if precision.friend == target {
            switch precision.availability {
            case .searching, .ranging: running = true
            default: running = false
            }
        }
        if !running, now.timeIntervalSince(lastPrecisionStart) > precisionBackoff {
            lastPrecisionStart = now
            precisionBackoff = min(30, precisionBackoff * 2)
            precisionTarget = target
            startPrecision(target)
        }
    }

    /// With nobody selected, ultra-wideband still runs toward one friend within reach, so two
    /// phones held together show their real distance on the map without anyone tapping. The one
    /// already being ranged is kept while it stays within reach; otherwise the nearest friend
    /// heard directly over Bluetooth, then the nearest by GPS.
    private func automaticPrecisionTarget() -> FriendID? {
        let candidates = friends.filter { !$0.isPaused }
        func gpsDistance(_ friend: FriendState) -> Double? {
            guard let mine = me.coordinate, let theirs = friend.coordinate else { return nil }
            return Geo.distanceMeters(from: mine, to: theirs)
        }
        func withinReach(_ friend: FriendState) -> Bool {
            if friend.source == .bluetooth { return true }
            guard let distance = gpsDistance(friend) else { return false }
            return distance - (me.accuracyMeters ?? 30) - (friend.accuracyMeters ?? 30) <= Self.precisionRangeMeters
        }
        if let current = precisionTarget, let friend = candidates.first(where: { $0.id == current }), withinReach(friend) {
            return current
        }
        let reachable = candidates.filter(withinReach)
        let direct = reachable.filter { $0.source == .bluetooth }
        let pool = direct.isEmpty ? reachable : direct
        return pool.min { (gpsDistance($0) ?? .infinity) < (gpsDistance($1) ?? .infinity) }?.id
    }

    private static let precisionAskedKey = "ff.precisionPermissionAsked"
    /// By GPS; generous, because GPS is poor indoors and ultra-wideband reaches a few tens of metres.
    private static let precisionRangeMeters = 80.0
    /// Once ranging toward someone, keep at it out to here: a GPS jump must not flip it off.
    private static let precisionKeepMeters = 150.0

    func stopPrecision() {
        Task { [finder] in await finder.stopPrecisionFinding() }
    }
}

/// One ultra-wideband measurement toward a friend, with the time it arrived.
struct PreciseSample: Equatable {
    let friend: FriendID
    let range: PreciseRange
    let at: Date
}
