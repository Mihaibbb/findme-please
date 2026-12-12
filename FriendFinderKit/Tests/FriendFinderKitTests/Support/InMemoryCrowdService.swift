import Foundation
@testable import FriendFinderKit

/// A `CrowdService` in memory: records every call with the test clock's time, answers
/// counts with `countsAnswer`, fails while `isFailing`, and parks calls while `holdsCalls`
/// until the test releases them (a cancelled parked call stops waiting and throws).
final class InMemoryCrowdService: CrowdService, @unchecked Sendable {
    // @unchecked: every mutable property is guarded by `lock`.

    struct ReportCall: Equatable, Sendable {
        let reports: [CrowdReport]
        let at: Date
    }

    struct CountsCall: Equatable, Sendable {
        let cell: CrowdCell
        let radius: Int
        let at: Date
    }

    /// Its description carries what must never reach a log.
    struct LeakyError: Error, CustomStringConvertible {
        let detail: String
        var description: String { "failed for \(detail)" }
    }

    private let lock = NSLock()
    private let clock: WallClock
    private var reportCallsValue: [ReportCall] = []
    private var countsCallsValue: [CountsCall] = []
    private var failing = false
    private var holding = false
    private var answer = CrowdCounts(total: 0, cells: [], serverTime: Date(timeIntervalSince1970: 0))
    private var parked: [UInt64: CheckedContinuation<Void, Never>] = [:]
    private var nextParkID: UInt64 = 0
    private var parkWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var maxActiveReports = 0
    private var maxActiveCounts = 0
    private var activeReports = 0
    private var activeCounts = 0

    init(clock: WallClock) {
        self.clock = clock
    }

    var reportCalls: [ReportCall] { locked { reportCallsValue } }
    var countsCalls: [CountsCall] { locked { countsCallsValue } }
    /// The most report calls, and the most counts calls, that were running at once.
    var maxConcurrent: (reports: Int, counts: Int) { locked { (maxActiveReports, maxActiveCounts) } }
    var parkedCount: Int { locked { parked.count } }

    var isFailing: Bool {
        get { locked { failing } }
        set { locked { failing = newValue } }
    }

    var holdsCalls: Bool {
        get { locked { holding } }
        set { locked { holding = newValue } }
    }

    var countsAnswer: CrowdCounts {
        get { locked { answer } }
        set { locked { answer = newValue } }
    }

    func report(_ reports: [CrowdReport]) async throws {
        let now = clock.now()
        locked {
            reportCallsValue.append(ReportCall(reports: reports, at: now))
            activeReports += 1
            maxActiveReports = max(maxActiveReports, activeReports)
        }
        defer { locked { activeReports -= 1 } }
        try await parkIfHolding()
        if isFailing { throw LeakyError(detail: reports.map { "\($0.cell.id) \($0.token)" }.joined()) }
    }

    func counts(around cell: CrowdCell, radius: Int) async throws -> CrowdCounts {
        let now = clock.now()
        locked {
            countsCallsValue.append(CountsCall(cell: cell, radius: radius, at: now))
            activeCounts += 1
            maxActiveCounts = max(maxActiveCounts, activeCounts)
        }
        defer { locked { activeCounts -= 1 } }
        try await parkIfHolding()
        if isFailing { throw LeakyError(detail: cell.id) }
        return countsAnswer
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
