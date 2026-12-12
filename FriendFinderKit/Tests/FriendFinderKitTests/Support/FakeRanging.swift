import Foundation
@testable import FriendFinderKit

/// A UWB radio for tests: hands out fake tokens of a chosen size, records what the session
/// asks of it, and lets the test emit events.
final class FakeRanging: PrecisionRanging, @unchecked Sendable {
    private let lock = NSLock()
    private var capabilitiesValue: PrecisionCapabilities
    private var tokenSize: Int
    private var seed: UInt8
    private var handler: (@Sendable (PrecisionRangingEvent, UInt64) -> Void)?

    private(set) var tokensMade: [Data] = []
    private(set) var begins: [(peerToken: Data, cameraAssistance: Bool)] = []
    private(set) var stopCount = 0
    /// How many times `primePermission()` was called.
    private(set) var primeCount = 0
    /// The token of the session that is live now (made and not stopped), if any.
    private(set) var liveToken: Data?
    /// The generation of the last session made (live or not); 0 before the first.
    private(set) var generation: UInt64 = 0
    /// The peer token the live session runs against, if `begin` was called.
    private(set) var runningPeerToken: Data?
    /// When `false`, `begin` fails as for a token that does not decode.
    var beginSucceeds = true

    init(
        capabilities: PrecisionCapabilities = .init(supportsDistance: true, supportsDirection: false, supportsCameraAssistance: true),
        tokenSize: Int = 400,
        seed: UInt8 = 1
    ) {
        capabilitiesValue = capabilities
        self.tokenSize = tokenSize
        self.seed = seed
    }

    static var unsupported: FakeRanging { FakeRanging(capabilities: .none) }

    var capabilities: PrecisionCapabilities { lock.withLock { capabilitiesValue } }

    func makeLocalToken() -> PrecisionLocalToken? {
        lock.withLock {
            guard capabilitiesValue.supportsDistance else { return nil }
            let index = UInt8(truncatingIfNeeded: tokensMade.count)
            // Distinct per phone (seed) and per session (index), varied along its length.
            let token = Data((0..<tokenSize).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ Int(seed) &* 31 &+ Int(index) &* 101) })
            tokensMade.append(token)
            liveToken = token
            runningPeerToken = nil
            generation += 1
            return PrecisionLocalToken(data: token, generation: generation)
        }
    }

    func begin(peerToken: Data, cameraAssistance: Bool) -> Bool {
        lock.withLock {
            begins.append((peerToken, cameraAssistance))
            guard beginSucceeds, liveToken != nil else { return false }
            runningPeerToken = peerToken
            return true
        }
    }

    func primePermission() {
        lock.withLock { primeCount += 1 }
    }

    func stop() {
        lock.withLock {
            stopCount += 1
            liveToken = nil
            runningPeerToken = nil
        }
    }

    func setHandler(_ handler: @escaping @Sendable (_ event: PrecisionRangingEvent, _ generation: UInt64) -> Void) {
        lock.withLock { self.handler = handler }
    }

    /// Calls the handler synchronously, as the real radio would on its own queue, stamped with
    /// `generation` (by default that of the last session made).
    func emit(_ event: PrecisionRangingEvent, generation: UInt64? = nil) {
        let (handler, current) = lock.withLock { (self.handler, self.generation) }
        handler?(event, generation ?? current)
    }
}
