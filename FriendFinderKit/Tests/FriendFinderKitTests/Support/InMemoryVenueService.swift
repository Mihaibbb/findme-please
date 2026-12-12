import Foundation
@testable import FriendFinderKit

/// A `VenueService` in memory: records every call with the test clock's time, answers from
/// settable values, throws the set error per kind, and parks calls while `holdsCalls` until
/// the test releases them (a cancelled parked call stops waiting and throws).
final class InMemoryVenueService: VenueService, @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.

    enum Kind: Hashable, Sendable {
        case places
        case announcements
        case publish
        case save
        case delete
        case stats
    }

    struct Call: Sendable {
        let kind: Kind
        let at: Date
        var id: String?
        var draft: PlaceDraft?
        var cells: [CrowdCell] = []
        var token: String?
        var parts: [Data] = []
    }

    /// Its description carries what must never reach a log.
    struct LeakyError: Error, CustomStringConvertible {
        let detail: String
        var description: String { "failed for \(detail)" }
    }

    private let lock = NSLock()
    private let clock: WallClock
    private var callsValue: [Call] = []
    private var errors: [Kind: any Error] = [:]
    private var holding = false
    private var placesValue: (total: Int, places: [RawPlace]) = (0, [])
    private var announcementsValue: [[Data]] = []
    private var statsValue = VenueStats(
        activeTokens: 0, occupiedCells: 0, activeGroups: 0, storedPackets: 0,
        places: 0, announcements: 0, history: [], fetchedAt: Date(timeIntervalSince1970: 0)
    )
    private var parked: [UInt64: CheckedContinuation<Void, Never>] = [:]
    private var nextParkID: UInt64 = 0
    private var parkWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var active: [Kind: Int] = [:]
    private var maxActive: [Kind: Int] = [:]

    init(clock: WallClock) {
        self.clock = clock
    }

    var calls: [Call] { locked { callsValue } }
    var parkedCount: Int { locked { parked.count } }

    func calls(_ kind: Kind) -> [Call] { calls.filter { $0.kind == kind } }

    /// The most calls of `kind` that were running at once.
    func maxConcurrent(_ kind: Kind) -> Int { locked { maxActive[kind] ?? 0 } }

    func setError(_ error: (any Error)?, for kind: Kind) {
        locked { errors[kind] = error }
    }

    var holdsCalls: Bool {
        get { locked { holding } }
        set { locked { holding = newValue } }
    }

    var placesAnswer: (total: Int, places: [RawPlace]) {
        get { locked { placesValue } }
        set { locked { placesValue = newValue } }
    }

    var announcementsAnswer: [[Data]] {
        get { locked { announcementsValue } }
        set { locked { announcementsValue = newValue } }
    }

    var statsAnswer: VenueStats {
        get { locked { statsValue } }
        set { locked { statsValue = newValue } }
    }

    func places() async throws -> (total: Int, places: [RawPlace]) {
        try await perform(Call(kind: .places, at: clock.now()))
        return placesAnswer
    }

    func savePlace(id: String, draft: PlaceDraft, cells: [CrowdCell], organizerToken: String) async throws {
        try await perform(Call(kind: .save, at: clock.now(), id: id, draft: draft, cells: cells, token: organizerToken))
    }

    func deletePlace(id: String, organizerToken: String) async throws {
        try await perform(Call(kind: .delete, at: clock.now(), id: id, token: organizerToken))
    }

    func announcements() async throws -> [[Data]] {
        try await perform(Call(kind: .announcements, at: clock.now()))
        return announcementsAnswer
    }

    func publishAnnouncement(parts: [Data]) async throws {
        try await perform(Call(kind: .publish, at: clock.now(), parts: parts))
    }

    func stats(organizerToken: String) async throws -> VenueStats {
        try await perform(Call(kind: .stats, at: clock.now(), token: organizerToken))
        return statsAnswer
    }

    /// Resumes every parked call.
    func releaseAll() {
        let continuations = locked { () -> [CheckedContinuation<Void, Never>] in
            let all = Array(parked.values)
            parked.removeAll()
            return all
        }
        for continuation in continuations { continuation.resume() }
    }

    /// Waits until at least `count` calls are parked.
    func waitUntilParked(count: Int = 1) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready = locked { () -> Bool in
                if parked.count >= count { return true }
                parkWaiters.append((count, continuation))
                return false
            }
            if ready { continuation.resume() }
        }
    }

    private func perform(_ call: Call) async throws {
        let kind = call.kind
        locked {
            callsValue.append(call)
            active[kind, default: 0] += 1
            maxActive[kind] = max(maxActive[kind] ?? 0, active[kind] ?? 0)
        }
        defer { locked { active[kind, default: 0] -= 1 } }
        try await parkIfHolding()
        if let error = locked({ errors[kind] }) { throw error }
    }

    private func parkIfHolding() async throws {
        guard holdsCalls else { return }
        let id = locked { () -> UInt64 in
            nextParkID += 1
            return nextParkID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let (cancelled, readyWaiters) = locked { () -> (Bool, [CheckedContinuation<Void, Never>]) in
                    if Task.isCancelled { return (true, []) }
                    parked[id] = continuation
                    let ready = parkWaiters.filter { parked.count >= $0.count }.map(\.continuation)
                    parkWaiters.removeAll { parked.count >= $0.count }
                    return (false, ready)
                }
                if cancelled { continuation.resume() }
                for waiter in readyWaiters { waiter.resume() }
            }
        } onCancel: {
            let continuation = locked { parked.removeValue(forKey: id) }
            continuation?.resume()
        }
        try Task.checkCancellation()
    }

    private func locked<T>(_ work: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return work()
    }
}
