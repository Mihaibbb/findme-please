import Foundation
import os

extension Log {
    static let venue = Logger(subsystem: "app.findme.FriendFinderKit", category: "venue")
}

/// Counters of `VenueSync`, for diagnostics and tests. Never carries content.
struct VenueSyncCounters: Sendable, Equatable {
    var placesFetches = 0
    var placesFailures = 0
    /// Places from the server left out for a malformed id or coordinate, or a repeated id.
    var placesSkipped = 0
    var announcementFetches = 0
    var announcementFailures = 0
    var uploadsDone = 0
    var uploadFailures = 0
    /// Uploads given up after `uploadGiveUpAfter`, refused as malformed, or pushed out.
    var uploadsDropped = 0
    var organizerCalls = 0
    var organizerFailures = 0
}

/// Keeps the venue's places and announcements in step with the backend, uploads
/// announcements, and runs the organizer's place edits and statistics.
///
/// While started: places are fetched at once and every `placesInterval`, announcements at
/// once and every `announcementsInterval`. Calls of one kind never overlap: a call that timed
/// out or was stopped keeps its slot until it returns, or for at most `drainTimeout`.
/// Failures are counted and logged by kind only, and never stop later attempts.
///
/// Fetched announcement parts are handed up untouched (verifying them is the caller's job).
/// An announcement handed to `uploadAnnouncement` is uploaded at once while started, and
/// retried every `uploadRetryInterval` while it fails, until `uploadGiveUpAfter` has passed
/// since it was handed over; while stopped it waits. Uploading one ID twice is harmless.
///
/// Never logs an announcement's text, a key, a token, a name, a cell or a coordinate.
///
/// Concurrency: one private serial queue owns every mutable property, as in `CrowdReporter`.
/// The synchronous methods enter it synchronously (inline when already on it, so a handler
/// may call them). Service calls run in `Task`s that hop back onto the queue with their
/// result. Both handlers are invoked on the queue; they should only hop elsewhere.
final class VenueSync: @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`; the rest is immutable or thread-safe.

    typealias PlacesHandler = @Sendable (PlacesSnapshot) -> Void
    typealias AnnouncementPartsHandler = @Sendable ([[Data]]) -> Void

    private enum Kind: Hashable {
        case places
        case announcements
        /// Keyed by the announcement ID (bytes 1..<9 of its first part).
        case upload(UInt64)

        /// Used in log lines; never carries data.
        var label: String {
            switch self {
            case .places: return "places fetch"
            case .announcements: return "announcements fetch"
            case .upload: return "announcement upload"
            }
        }
    }

    private enum Outcome: Sendable {
        case places(total: Int, places: [RawPlace])
        case announcements([[Data]])
        case uploaded
        case failed(String)
    }

    private struct Request {
        let id: UInt64
        let task: Task<Void, Never>
        let timeout: MeshScheduledWork
        /// Set once the call timed out or was stopped: its result no longer counts.
        var abandoned = false
        var drain: MeshScheduledWork?

        func cancelTimers() {
            timeout.cancel()
            drain?.cancel()
        }
    }

    private struct Upload {
        let key: UInt64
        let parts: [Data]
        let deadline: Date
        var retry: MeshScheduledWork?
    }

    /// Wraps the injected generator so it can be stored and used with `inout`.
    private struct AnyGenerator: RandomNumberGenerator {
        var base: any RandomNumberGenerator
        mutating func next() -> UInt64 { base.next() }
    }

    private static let logCapacity = 64

    private let service: any VenueService
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let config: VenueSyncConfig
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.venue")
    private let queueKey = DispatchSpecificKey<Void>()
    private let placesTick: RepeatingTick
    private let announcementsTick: RepeatingTick

    // MARK: Queue-confined state

    private var random: AnyGenerator
    private var isStarted = false
    /// Bumped by `start` and `stop`, so a tick queued before either is ignored.
    private var runGeneration: UInt64 = 0
    private var requests: [Kind: Request] = [:]
    private var nextRequestID: UInt64 = 0
    private var uploads: [Upload] = []
    private var placesRefreshPending = false
    private var snapshotValue = PlacesSnapshot.empty
    private var placesHandler: PlacesHandler?
    private var announcementPartsHandler: AnnouncementPartsHandler?
    private var countersValue = VenueSyncCounters()
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []
    private var recentLogLines: [String] = []

    init(
        service: any VenueService,
        clock: WallClock,
        scheduler: MeshScheduler,
        config: VenueSyncConfig = .standard,
        random: any RandomNumberGenerator = SystemRandomNumberGenerator()
    ) {
        self.service = service
        self.clock = clock
        self.scheduler = scheduler
        self.config = config
        self.random = AnyGenerator(base: random)
        self.placesTick = RepeatingTick(scheduler: scheduler)
        self.announcementsTick = RepeatingTick(scheduler: scheduler)
        queue.setSpecific(key: queueKey, value: ())
    }

    deinit {
        placesTick.cancel()
        announcementsTick.cancel()
        for request in requests.values {
            request.task.cancel()
            request.cancelTimers()
        }
        for upload in uploads { upload.retry?.cancel() }
        for waiter in idleWaiters { waiter.resume() }
    }

    // MARK: Surface

    func start() {
        sync {
            guard !isStarted else { return }
            isStarted = true
            runGeneration &+= 1
            let generation = runGeneration
            note("started")
            placesTick.start(interval: config.placesInterval) { [weak self] in
                guard let self else { return }
                self.queue.async { self.tick(.places, generation: generation) }
            }
            announcementsTick.start(interval: config.announcementsInterval) { [weak self] in
                guard let self else { return }
                self.queue.async { self.tick(.announcements, generation: generation) }
            }
            fetch(.places)
            fetch(.announcements)
            for key in uploads.map(\.key) { attemptUpload(key) }
        }
    }

    /// Stops polling, cancels every call in flight and every upload retry. Waiting uploads
    /// are kept (their deadline still runs) and resume at the next `start`. The last places
    /// snapshot is kept.
    func stop() {
        sync {
            guard isStarted else { return }
            isStarted = false
            runGeneration &+= 1
            placesTick.cancel()
            announcementsTick.cancel()
            placesRefreshPending = false
            for kind in Array(requests.keys) { abandon(kind) }
            for index in uploads.indices {
                uploads[index].retry?.cancel()
                uploads[index].retry = nil
            }
            note("stopped")
            resumeIdleWaitersIfIdle()
        }
    }

    func setPlacesHandler(_ handler: @escaping PlacesHandler) {
        sync { placesHandler = handler }
    }

    func setAnnouncementPartsHandler(_ handler: @escaping AnnouncementPartsHandler) {
        sync { announcementPartsHandler = handler }
    }

    func placesSnapshot() -> PlacesSnapshot {
        sync { snapshotValue }
    }

    func counters() -> VenueSyncCounters {
        sync { countersValue }
    }

    func recentLog() -> [String] {
        sync { recentLogLines }
    }

    /// Uploads the signed parts of one announcement, best effort (see the type's comment).
    /// Parts whose first part is too short to carry an ID are dropped.
    func uploadAnnouncement(parts: [Data]) {
        sync {
            guard let key = Self.announcementKey(parts) else {
                countersValue.uploadsDropped += 1
                note("announcement upload refused")
                return
            }
            guard !uploads.contains(where: { $0.key == key }) else { return }
            uploads.append(Upload(key: key, parts: parts, deadline: clock.now().addingTimeInterval(config.uploadGiveUpAfter)))
            while uploads.count > max(1, config.maxPendingUploads) {
                dropUpload(uploads[0].key, reason: "announcement upload pushed out")
            }
            attemptUpload(key)
        }
    }

    /// Validates `draft`, computes its covering cells and saves it as `id` (a new random
    /// 16-hex id when `nil`); then refreshes places at once while started. Returns the id.
    ///
    /// Throws `VenueError.invalidPlace` for a draft or id that does not fit,
    /// `VenueError.notOrganizer` when the token is refused, `VenueError.unavailable` otherwise.
    func savePlace(_ draft: PlaceDraft, id: String?, organizerToken: String) async throws -> String {
        let valid = try draft.validated()
        let placeID: String
        if let id {
            guard VenueIdentifier.isValid(id) else { throw VenueError.invalidPlace }
            placeID = id
        } else {
            placeID = sync { newPlaceID() }
        }
        let cells = CrowdCell.cells(covering: valid.coordinate, radiusMeters: Double(valid.radiusMeters))
        try await organizerCall("place save") {
            try await $0.savePlace(id: placeID, draft: valid, cells: cells, organizerToken: organizerToken)
        }
        sync { refreshPlaces() }
        return placeID
    }

    /// Deletes the place `id`, then refreshes places at once while started.
    func deletePlace(id: String, organizerToken: String) async throws {
        guard VenueIdentifier.isValid(id) else { throw VenueError.invalidPlace }
        try await organizerCall("place delete") {
            try await $0.deletePlace(id: id, organizerToken: organizerToken)
        }
        sync { refreshPlaces() }
    }

    func stats(organizerToken: String) async throws -> VenueStats {
        try await organizerCall("stats") { try await $0.stats(organizerToken: organizerToken) }
    }

    /// Resumes once no polling or upload call holds a slot.
    func waitUntilIdle() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                if isIdle { continuation.resume() } else { idleWaiters.append(continuation) }
            }
        }
    }

    // MARK: Organizer calls

    private func organizerCall<T: Sendable>(
        _ label: String,
        _ call: @Sendable (any VenueService) async throws -> T
    ) async throws -> T {
        do {
            let value = try await call(service)
            sync { countersValue.organizerCalls += 1 }
            return value
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let mapped = Self.venueError(for: error)
            sync {
                countersValue.organizerFailures += 1
                note("\(label) failed (\(mapped))")
            }
            throw mapped
        }
    }

    static func venueError(for error: any Error) -> VenueError {
        if let error = error as? VenueError { return error }
        if let error = error as? any VenueErrorConvertible { return error.venueError }
        return .unavailable
    }

    private func newPlaceID() -> String {
        String(format: "%016llx", random.next())
    }

    // MARK: Polling

    private func tick(_ kind: Kind, generation: UInt64) {
        guard isStarted, generation == runGeneration else { return }
        fetch(kind)
    }

    private func fetch(_ kind: Kind) {
        guard isStarted, requests[kind] == nil else { return }
        switch kind {
        case .places:
            launch(.places) { service in
                let answer = try await service.places()
                return .places(total: answer.total, places: answer.places)
            }
        case .announcements:
            launch(.announcements) { .announcements(try await $0.announcements()) }
        case .upload:
            break
        }
    }

    private func refreshPlaces() {
        guard isStarted else { return }
        if requests[.places] != nil {
            placesRefreshPending = true
        } else {
            fetch(.places)
        }
    }

    // MARK: Uploads

    private func attemptUpload(_ key: UInt64) {
        guard isStarted, let index = uploads.firstIndex(where: { $0.key == key }) else { return }
        uploads[index].retry?.cancel()
        uploads[index].retry = nil
        if clock.now() > uploads[index].deadline {
            dropUpload(key, reason: "announcement upload given up")
            return
        }
        if requests[.upload(key)] != nil {
            // An abandoned call still holds the slot: try again later.
            scheduleRetry(key)
            return
        }
        let parts = uploads[index].parts
        launch(.upload(key)) { service in
            try await service.publishAnnouncement(parts: parts)
            return .uploaded
        }
    }

    private func scheduleRetry(_ key: UInt64) {
        guard isStarted, let index = uploads.firstIndex(where: { $0.key == key }) else { return }
        uploads[index].retry?.cancel()
        let next = clock.now().addingTimeInterval(config.uploadRetryInterval)
        guard next <= uploads[index].deadline else {
            dropUpload(key, reason: "announcement upload given up")
            return
        }
        let generation = runGeneration
        uploads[index].retry = scheduler.schedule(after: config.uploadRetryInterval) { [weak self] in
            guard let self else { return }
            self.queue.async {
                guard self.isStarted, generation == self.runGeneration else { return }
                self.attemptUpload(key)
            }
        }
    }

    private func dropUpload(_ key: UInt64, reason: String) {
        guard let index = uploads.firstIndex(where: { $0.key == key }) else { return }
        uploads[index].retry?.cancel()
        uploads.remove(at: index)
        if requests[.upload(key)] != nil { abandon(.upload(key)) }
        countersValue.uploadsDropped += 1
        note(reason)
    }

    /// The 8-byte announcement ID at offset 1 of the first part, big-endian.
    static func announcementKey(_ parts: [Data]) -> UInt64? {
        guard let first = parts.first, first.count >= 9 else { return nil }
        return first.dropFirst().prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    }

    // MARK: Requests

    private var isIdle: Bool { requests.isEmpty }

    private func launch(_ kind: Kind, _ call: @escaping @Sendable (any VenueService) async throws -> Outcome) {
        nextRequestID &+= 1
        let id = nextRequestID
        let label = kind.label
        let service = self.service
        let task = Task { [weak self] in
            let outcome: Outcome
            do {
                outcome = try await call(service)
            } catch {
                // Only the type: an error's description may carry content.
                outcome = .failed("\(label) failed (\(type(of: error)))")
            }
            guard let self else { return }
            self.queue.async { self.finish(kind, id: id, outcome) }
        }
        let timeout = scheduler.schedule(after: config.requestTimeout) { [weak self] in
            guard let self else { return }
            self.queue.async { self.timedOut(kind, id: id) }
        }
        requests[kind] = Request(id: id, task: task, timeout: timeout)
    }

    private func finish(_ kind: Kind, id: UInt64, _ outcome: Outcome) {
        guard let request = requests[kind], request.id == id else { return }
        request.cancelTimers()
        requests[kind] = nil
        if !request.abandoned { handle(kind, outcome) }
        slotFreed(kind)
    }

    private func timedOut(_ kind: Kind, id: UInt64) {
        guard let request = requests[kind], request.id == id, !request.abandoned else { return }
        abandon(kind)
        handle(kind, .failed("\(kind.label) timed out"))
    }

    /// Cancels the call of `kind`; it keeps its slot until it returns or `drainTimeout` passes.
    private func abandon(_ kind: Kind) {
        guard var request = requests[kind], !request.abandoned else { return }
        request.abandoned = true
        request.task.cancel()
        request.timeout.cancel()
        let id = request.id
        request.drain = scheduler.schedule(after: config.drainTimeout) { [weak self] in
            guard let self else { return }
            self.queue.async { self.drained(kind, id: id) }
        }
        requests[kind] = request
    }

    private func drained(_ kind: Kind, id: UInt64) {
        guard let request = requests[kind], request.id == id, request.abandoned else { return }
        requests[kind] = nil
        note("\(kind.label) slot released")
        slotFreed(kind)
    }

    private func slotFreed(_ kind: Kind) {
        if case .places = kind, placesRefreshPending, isStarted {
            placesRefreshPending = false
            fetch(.places)
        }
        resumeIdleWaitersIfIdle()
    }

    private func handle(_ kind: Kind, _ outcome: Outcome) {
        switch outcome {
        case .places(let total, let raws):
            countersValue.placesFetches += 1
            setSnapshot(makeSnapshot(total: total, raws: raws))
        case .announcements(let parts):
            countersValue.announcementFetches += 1
            if !parts.isEmpty { announcementPartsHandler?(parts) }
        case .uploaded:
            countersValue.uploadsDone += 1
            if case .upload(let key) = kind, let index = uploads.firstIndex(where: { $0.key == key }) {
                uploads[index].retry?.cancel()
                uploads.remove(at: index)
            }
        case .failed(let description):
            switch kind {
            case .places: countersValue.placesFailures += 1
            case .announcements: countersValue.announcementFailures += 1
            case .upload: countersValue.uploadFailures += 1
            }
            note(description)
            if case .upload(let key) = kind { scheduleRetry(key) }
        }
    }

    private func makeSnapshot(total: Int, raws: [RawPlace]) -> PlacesSnapshot {
        var seen = Set<String>()
        var places: [Place] = []
        for raw in raws {
            guard VenueIdentifier.isValid(raw.id), raw.coordinate.isValidPlaceCoordinate, seen.insert(raw.id).inserted else {
                countersValue.placesSkipped += 1
                continue
            }
            places.append(Place(
                id: raw.id,
                name: raw.name,
                category: PlaceCategory(rawValue: raw.category) ?? .other,
                coordinate: raw.coordinate,
                radiusMeters: raw.radiusMeters,
                count: raw.count,
                total: total
            ))
        }
        return PlacesSnapshot(places: places, total: total, updatedAt: clock.now())
    }

    private func setSnapshot(_ snapshot: PlacesSnapshot) {
        guard snapshot != snapshotValue else { return }
        snapshotValue = snapshot
        placesHandler?(snapshot)
    }

    private func resumeIdleWaitersIfIdle() {
        guard isIdle, !idleWaiters.isEmpty else { return }
        let waiters = idleWaiters
        idleWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func sync<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil { return work() }
        return queue.sync(execute: work)
    }

    /// Log lines are fixed strings, error type names or `VenueError` cases; never content.
    private func note(_ line: String) {
        Log.venue.info("\(line, privacy: .public)")
        recentLogLines.append(line)
        if recentLogLines.count > Self.logCapacity {
            recentLogLines.removeFirst(recentLogLines.count - Self.logCapacity)
        }
    }
}
