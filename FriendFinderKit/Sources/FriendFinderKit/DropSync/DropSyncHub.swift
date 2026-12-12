import CryptoKit
import Foundation

/// What the hub needs from the mesh: `MeshRelay` in the app, a recorder in tests.
protocol DropFrameSender: AnyObject, Sendable {
    func makeHeader(type: MeshFrameType, payloadLength: Int) -> MeshFrameHeader
    func send(_ frame: MeshFrame, to target: LinkTarget)
}

extension MeshRelay: DropFrameSender {}

/// Everything Drop Sync keeps: the drops still to fire, the DJ passes heard, this phone's own
/// DJ code. All state is confined to `queue`. See WIRE_FORMAT §14 for the rules.
///
/// Receiving: the mesh has already relayed the frame (rules 1 to 4a). A pass is kept when the
/// organizer key verifies it and it has not expired. A drop is kept when it is not late
/// (`DropRules.lateGrace` after `fireAt`), not too far ahead, its signature verifies (organizer
/// key, or the key of a pass held that covers `fireAt`) and it keeps `DropRules.minimumGap`
/// from every drop held. A pass-signed drop whose pass has not arrived yet waits for it until
/// it would be late.
///
/// Sending: the drop (after its pass, when signed by a DJ key) goes out at once and again after
/// `copyDelays`, each copy a fresh frame; every phone holding a drop that has not fired sends
/// it (and its pass) to each new neighbour, so phones that arrive later still get it.
final class DropSyncHub: @unchecked Sendable {
    // @unchecked: mutable state is confined to `queue`.

    struct Counters: Equatable, Sendable {
        var accepted = 0
        var duplicates = 0
        var late = 0
        var tooEarly = 0
        var badSignature = 0
        var waitingForPass = 0
        var tooClose = 0
        var full = 0
        var malformed = 0
        var passesAccepted = 0
        var framesSent = 0
    }

    enum Outcome: Equatable {
        case accepted
        case duplicate
        case late
        case tooEarly
        case badSignature
        case waitingForPass
        case tooClose
        case full
    }

    static let copyDelays: [TimeInterval] = [0.5, 1.5]
    static let maxHeld = 16
    static let maxPasses = 32
    static let maxPending = 16

    private struct Held {
        let drop: Drop
        let raw: Data
        /// The pass that signs it, sent along with it; nil for an organizer drop.
        let pass: Data?
    }

    private let sender: DropFrameSender
    private let clock: WallClock
    private let scheduler: MeshScheduler
    private let organizerKey: OrganizerPublicKey?
    private let store: DropAccessStore
    private let queue = DispatchQueue(label: "app.findme.FriendFinderKit.drop")
    private let upcomingOut: Broadcaster<[Drop]>
    private let accessOut: Broadcaster<DropAccess>

    // MARK: Queue-confined state

    private var held: [UInt64: Held] = [:]
    private var passes: [UInt64: DropPass] = [:]
    private var pending: [UInt64: DropEnvelope] = [:]
    private var credentials: (key: Curve25519.Signing.PrivateKey, pass: DropPass)?
    private var loaded = false
    private var pruneWork: MeshScheduledWork?
    private var pruneGeneration: UInt64 = 0
    private var copyWork: [MeshScheduledWork] = []
    private var counterValues = Counters()

    init(
        sender: DropFrameSender,
        clock: WallClock,
        scheduler: MeshScheduler,
        organizerKey: OrganizerPublicKey?,
        store: DropAccessStore
    ) {
        self.sender = sender
        self.clock = clock
        self.scheduler = scheduler
        self.organizerKey = organizerKey
        self.store = store
        self.upcomingOut = Broadcaster(initial: [], replaysLatest: true, bufferSize: 1)
        self.accessOut = Broadcaster(initial: DropAccess(), replaysLatest: true, bufferSize: 1)
    }

    deinit {
        pruneWork?.cancel()
        for work in copyWork { work.cancel() }
        upcomingOut.finish()
        accessOut.finish()
    }

    // MARK: - API (any thread but `queue`)

    var upcomingDrops: AsyncStream<[Drop]> { upcomingOut.stream() }

    var dropAccess: AsyncStream<DropAccess> {
        queue.sync { loadIfNeeded() }
        return accessOut.stream()
    }

    var counters: Counters { queue.sync { counterValues } }

    func currentDrops() -> [Drop] {
        queue.sync { sortedDrops() }
    }

    /// For tests: returns once everything handed to the hub so far has been handled.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// A drop or pass frame the mesh accepted. Called from the engine's queue.
    func receive(_ frame: MeshFrame, at now: Date) {
        queue.async { [self] in handle(frame, now: now) }
    }

    /// A new neighbour: send it every drop held that has not fired yet, with its pass.
    func neighbourReady(_ link: LinkID) {
        queue.async { [self] in
            let now = clock.now()
            for item in held.values where item.drop.fireAt > now {
                transmit(item, to: .only(link))
            }
        }
    }

    func sendDrop(
        fireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String,
        organizer: OrganizerCredentials?
    ) throws -> Drop {
        try queue.sync {
            loadIfNeeded()
            let now = clock.now()
            let lead = fireAt.timeIntervalSince(now)
            guard lead.isFinite, lead >= DropRules.minimumLead, lead <= DropRules.maximumLead else {
                throw DropError.invalidTime
            }
            guard DropRules.durationRange.contains(duration) else { throw DropError.invalidDuration }

            let id = UInt64.random(in: UInt64.min...UInt64.max)
            let sentAtMillis = Self.millis(now)
            let fireAtMillis = Self.millis(fireAt)
            let raw: Data
            if let organizer, organizerKey != nil {
                raw = try DropCodec.makeDrop(
                    id: id, sentAtMillis: sentAtMillis, fireAtMillis: fireAtMillis, duration: duration,
                    color: color, effect: effect, message: message, signer: .organizer, keyID: 0,
                    sign: { try organizer.sign($0) }
                )
            } else if let credentials, now < credentials.pass.validUntil, credentials.pass.covers(fireAt) {
                let key = credentials.key
                raw = try DropCodec.makeDrop(
                    id: id, sentAtMillis: sentAtMillis, fireAtMillis: fireAtMillis, duration: duration,
                    color: color, effect: effect, message: message, signer: .pass,
                    keyID: credentials.pass.keyID, sign: { try key.signature(for: $0) }
                )
                passes[credentials.pass.keyID] = credentials.pass
            } else {
                throw DropError.notAllowed
            }
            guard let envelope = DropCodec.decodeDrop(raw) else { throw DropError.notAllowed }

            switch accept(envelope, now: now) {
            case .accepted:
                break
            case .tooClose, .duplicate:
                throw DropError.tooClose
            case .late, .tooEarly:
                throw DropError.invalidTime
            case .badSignature, .waitingForPass, .full:
                throw DropError.notAllowed
            }
            guard let item = held[id] else { throw DropError.notAllowed }
            transmit(item, to: .all)
            for delay in Self.copyDelays {
                let work = scheduler.schedule(after: delay) { [weak self] in
                    self?.queue.async { [weak self] in
                        guard let self, let item = self.held[id], item.drop.fireAt > self.clock.now() else { return }
                        self.transmit(item, to: .all)
                    }
                }
                copyWork.append(work)
            }
            if copyWork.count > 32 { copyWork.removeFirst(copyWork.count - 32) }
            return item.drop
        }
    }

    func makePass(artistName: String, validFor: TimeInterval, organizer: OrganizerCredentials?) throws -> String {
        guard let organizer else { throw DropError.notAllowed }
        guard organizerKey != nil else { throw DropError.noOrganizerKey }
        guard validFor.isFinite, DropRules.passValidityRange.contains(validFor) else { throw DropError.invalidPass }
        let key = Curve25519.Signing.PrivateKey()
        let now = clock.now()
        let pass = try DropCodec.makePass(
            publicKey: key.publicKey.rawRepresentation,
            validFrom: now,
            validUntil: now.addingTimeInterval(validFor),
            artistName: artistName,
            credentials: organizer
        )
        return DropCodec.makeCode(seed: key.rawRepresentation, pass: pass)
    }

    func unlock(code: String) -> Bool {
        queue.sync {
            loadIfNeeded()
            guard let organizerKey,
                  let decoded = DropCodec.decodeCode(code, key: organizerKey),
                  clock.now() < decoded.pass.validUntil else { return false }
            credentials = decoded
            passes[decoded.pass.keyID] = decoded.pass
            store.saveCode(code.trimmingCharacters(in: .whitespacesAndNewlines))
            publishAccess()
            return true
        }
    }

    func lock() {
        queue.sync {
            loaded = true
            credentials = nil
            store.saveCode(nil)
            publishAccess()
        }
    }

    // MARK: - Receiving (queue)

    private func handle(_ frame: MeshFrame, now: Date) {
        loadIfNeeded()
        prunePending(now: now)
        switch frame.header.type {
        case .dropPass:
            guard let organizerKey, let pass = DropCodec.decodePass(frame.payload, key: organizerKey) else {
                counterValues.malformed += 1
                return
            }
            guard now < pass.validUntil else { return }
            if let known = passes[pass.keyID], known.validUntil >= pass.validUntil { return }
            passes[pass.keyID] = pass
            counterValues.passesAccepted += 1
            prunePasses(now: now)
            for envelope in pending.values where envelope.keyID == pass.keyID {
                pending.removeValue(forKey: envelope.id)
                _ = accept(envelope, now: now)
            }
        case .drop:
            guard let envelope = DropCodec.decodeDrop(frame.payload) else {
                counterValues.malformed += 1
                return
            }
            _ = accept(envelope, now: now)
        default:
            return
        }
    }

    /// Applies the receiving rules; keeps and publishes the drop when they pass.
    @discardableResult
    private func accept(_ envelope: DropEnvelope, now: Date) -> Outcome {
        let outcome = evaluate(envelope, now: now)
        switch outcome {
        case .accepted: counterValues.accepted += 1
        case .duplicate: counterValues.duplicates += 1
        case .late: counterValues.late += 1
        case .tooEarly: counterValues.tooEarly += 1
        case .badSignature: counterValues.badSignature += 1
        case .waitingForPass: counterValues.waitingForPass += 1
        case .tooClose: counterValues.tooClose += 1
        case .full: counterValues.full += 1
        }
        return outcome
    }

    private func evaluate(_ envelope: DropEnvelope, now: Date) -> Outcome {
        if held[envelope.id] != nil { return .duplicate }
        if now > envelope.fireAt.addingTimeInterval(DropRules.lateGrace) { return .late }
        let horizon = now.addingTimeInterval(DropRules.maximumLead + DropCodec.clockTolerance)
        if envelope.fireAt > horizon || envelope.sentAt > now.addingTimeInterval(DropCodec.clockTolerance) {
            return .tooEarly
        }

        let signer: DropSigner
        var passRaw: Data?
        switch envelope.signer {
        case .organizer:
            guard let organizerKey, DropCodec.verifiesOrganizerDrop(envelope, key: organizerKey) else {
                return .badSignature
            }
            signer = .organizer
        case .pass:
            guard let pass = passes[envelope.keyID] else {
                if pending.count < Self.maxPending || pending[envelope.id] != nil {
                    pending[envelope.id] = envelope
                }
                return .waitingForPass
            }
            guard pass.verifies(envelope), pass.covers(envelope.fireAt) else { return .badSignature }
            signer = .artist(name: pass.artistName)
            passRaw = pass.rawValue
        }

        pruneHeld(now: now)
        let gap = DropRules.minimumGap
        for other in held.values {
            let clear = envelope.fireAt >= other.drop.endsAt.addingTimeInterval(gap)
                || envelope.endsAt.addingTimeInterval(gap) <= other.drop.fireAt
            if !clear { return .tooClose }
        }
        guard held.count < Self.maxHeld else { return .full }

        held[envelope.id] = Held(drop: envelope.drop(signer: signer), raw: envelope.rawValue, pass: passRaw)
        pending.removeValue(forKey: envelope.id)
        publishDrops(now: now)
        return .accepted
    }

    // MARK: - Sending (queue)

    private func transmit(_ item: Held, to target: LinkTarget) {
        if let pass = item.pass {
            sendFrame(.dropPass, payload: pass, to: target)
        }
        sendFrame(.drop, payload: item.raw, to: target)
    }

    private func sendFrame(_ type: MeshFrameType, payload: Data, to target: LinkTarget) {
        let header = sender.makeHeader(type: type, payloadLength: payload.count)
        sender.send(MeshFrame(header: header, payload: payload), to: target)
        counterValues.framesSent += 1
    }

    // MARK: - State (queue)

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let code = store.loadCode() {
            if let organizerKey,
               let decoded = DropCodec.decodeCode(code, key: organizerKey),
               clock.now() < decoded.pass.validUntil {
                credentials = decoded
                passes[decoded.pass.keyID] = decoded.pass
            } else {
                // Expired, or made for another organizer key: of no use any more.
                store.saveCode(nil)
            }
        }
        publishAccess()
    }

    private func publishAccess() {
        accessOut.send(DropAccess(
            artistName: credentials?.pass.artistName,
            passValidUntil: credentials?.pass.validUntil
        ))
    }

    private func sortedDrops() -> [Drop] {
        held.values.map(\.drop).sorted { $0.fireAt < $1.fireAt }
    }

    private func publishDrops(now: Date) {
        pruneHeld(now: now)
        upcomingOut.send(sortedDrops())
        schedulePrune(now: now)
    }

    /// Removes the drops that have ended. Returns whether any was removed.
    @discardableResult
    private func pruneHeld(now: Date) -> Bool {
        let ended = held.filter { $0.value.drop.endsAt <= now }.map(\.key)
        for id in ended { held.removeValue(forKey: id) }
        return !ended.isEmpty
    }

    private func prunePending(now: Date) {
        let late = pending.filter { now > $0.value.fireAt.addingTimeInterval(DropRules.lateGrace) }.map(\.key)
        for id in late { pending.removeValue(forKey: id) }
    }

    private func prunePasses(now: Date) {
        let expired = passes.filter { $0.value.validUntil <= now }.map(\.key)
        for id in expired where id != credentials?.pass.keyID { passes.removeValue(forKey: id) }
        while passes.count > Self.maxPasses,
              let oldest = passes.filter({ $0.key != credentials?.pass.keyID })
                .min(by: { $0.value.validUntil < $1.value.validUntil }) {
            passes.removeValue(forKey: oldest.key)
        }
    }

    /// Runs `publishDrops` again when the next drop ends, so it leaves the list on time.
    private func schedulePrune(now: Date) {
        pruneWork?.cancel()
        pruneWork = nil
        guard let next = held.values.map(\.drop.endsAt).min() else { return }
        pruneGeneration &+= 1
        let generation = pruneGeneration
        let delay = max(0.05, next.timeIntervalSince(now) + 0.05)
        pruneWork = scheduler.schedule(after: delay) { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, generation == self.pruneGeneration else { return }
                self.publishDrops(now: self.clock.now())
            }
        }
    }

    private static func millis(_ date: Date) -> UInt64 {
        let value = (date.timeIntervalSince1970 * 1000).rounded()
        guard value.isFinite, value > 0 else { return 0 }
        return value >= Double(UInt64.max) ? UInt64.max : UInt64(value)
    }
}
