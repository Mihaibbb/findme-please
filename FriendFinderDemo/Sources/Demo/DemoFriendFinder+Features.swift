import FriendFinderKit
import Foundation

/// Fake state for the meeting point, seeking, precision finding and pairing.
final class DemoFeatures: @unchecked Sendable {
    private let lock = NSLock()
    var meetingPoint: MeetingPoint?
    var seek: SeekState?
    var incoming: [IncomingSeek] = []
    var precision = PrecisionState.idle
    var seekTask: Task<Void, Never>?
    var precisionTask: Task<Void, Never>?
    /// The pairing rehearsal that runs, its clock, and the phase last published (`.idle` when none).
    var pairing = PairingPhase.idle
    var pairingRehearsal: PairingRehearsal?
    var pairingTask: Task<Void, Never>?
    /// Drop Sync fakes (`DemoFriendFinder+DropSync.swift`): drops that have not ended, and the pass held.
    var drops: [Drop] = []
    var dropAccess = DropAccess()
    private var subscribers: [UUID: @Sendable () -> Void] = [:]

    func locked<T>(_ body: (DemoFeatures) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(self)
    }

    /// A stream that replays `read()` now and again after every `publish()`.
    func stream<Value: Sendable>(_ read: @escaping @Sendable (DemoFeatures) -> Value) -> AsyncStream<Value> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            continuation.yield(read(self))
            subscribers[id] = { [unowned self] in continuation.yield(read(self)) }
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.lock()
                self.subscribers[id] = nil
                self.lock.unlock()
            }
        }
    }

    /// Call after changing state with `locked`.
    func publish() {
        lock.lock()
        let all = Array(subscribers.values)
        lock.unlock()
        for notify in all { notify() }
    }
}

extension DemoFriendFinder {
    // MARK: Meeting point

    func setMeetingPoint(_ coordinate: Coordinate, label: String?) async {
        let now = Date().roundedToSecond
        let point = MeetingPoint(
            coordinate: coordinate, label: label, setBy: myID, isMine: true,
            setAt: now, expiresAt: now.addingTimeInterval(6 * 3600)
        )
        features.locked { $0.meetingPoint = point }
        features.publish()
    }

    func clearMeetingPoint() async {
        features.locked { $0.meetingPoint = nil }
        features.publish()
    }

    var meetingPoint: AsyncStream<MeetingPoint?> { features.stream { $0.meetingPoint } }

    func currentMeetingPoint() async -> MeetingPoint? { features.locked { $0.meetingPoint } }

    // MARK: Seeking

    func startSeeking(_ friend: FriendID) async {
        let started = Date()
        let task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            let updated = self.features.locked { features -> Bool in
                guard let current = features.seek, current.friend == friend, current.startedAt == started else { return false }
                features.seek = SeekState(friend: friend, startedAt: started, seenAt: Date())
                return true
            }
            guard updated else { return }
            self.features.publish()
            self.emit(.seekSeen(by: friend))
        }
        features.locked {
            $0.seekTask?.cancel()
            $0.seekTask = task
            $0.seek = SeekState(friend: friend, startedAt: started, seenAt: nil)
        }
        features.publish()
    }

    func stopSeeking() async {
        features.locked {
            $0.seekTask?.cancel()
            $0.seekTask = nil
            $0.seek = nil
        }
        features.publish()
    }

    func acknowledgeSeek(from friend: FriendID) async {
        features.locked { features in
            features.incoming = features.incoming.map {
                $0.from == friend ? IncomingSeek(from: $0.from, receivedAt: $0.receivedAt, acknowledged: true) : $0
            }
        }
        features.publish()
    }

    var seeking: AsyncStream<SeekState?> { features.stream { $0.seek } }

    var incomingSeeks: AsyncStream<[IncomingSeek]> { features.stream { $0.incoming } }

    /// With `-FFDemoSeek YES` (DEBUG), the first demo friend starts looking for me 6 s after launch.
    func startSeekDemoIfRequested() {
        #if DEBUG
        guard UserDefaults.standard.bool(forKey: "FFDemoSeek") else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, let first = self.friendStates(at: Date()).first?.id else { return }
            self.features.locked {
                $0.incoming = [IncomingSeek(from: first, receivedAt: Date(), acknowledged: false)]
            }
            self.features.publish()
            self.emit(.seekReceived(from: first))
        }
        #endif
    }

    // MARK: Precision finding

    var isPrecisionSupported: Bool { true }

    var precision: AsyncStream<PrecisionState> { features.stream { $0.precision } }

    /// Searching for a moment, then ranging: the distance shrinks from 6.0 m to 0.4 m over 20 s
    /// and the direction swings.
    func startPrecisionFinding(_ friend: FriendID) async {
        let task = Task { [weak self] in
            let begin = Date()
            while !Task.isCancelled {
                guard let self else { return }
                let elapsed = Date().timeIntervalSince(begin)
                let state: PrecisionState
                if elapsed < 1.5 {
                    state = PrecisionState(friend: friend, availability: .searching, reading: nil)
                } else {
                    let progress = min(1, (elapsed - 1.5) / 20)
                    let reading = PrecisionReading(
                        friend: friend,
                        distanceMeters: 6.0 - 5.6 * progress,
                        directionDegrees: 60 * sin(elapsed * 0.8),
                        directionNeedsCamera: false,
                        updatedAt: Date()
                    )
                    state = PrecisionState(friend: friend, availability: .ranging, reading: reading)
                }
                self.features.locked { $0.precision = state }
                self.features.publish()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        features.locked {
            $0.precisionTask?.cancel()
            $0.precisionTask = task
            $0.precision = PrecisionState(friend: friend, availability: .searching, reading: nil)
        }
        features.publish()
    }

    func stopPrecisionFinding() async {
        features.locked {
            $0.precisionTask?.cancel()
            $0.precisionTask = nil
            $0.precision = .idle
        }
        features.publish()
    }
}

private extension Date {
    var roundedToSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down)) }
}
