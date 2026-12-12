import Foundation

/// A pairing attempt played entirely inside this process, for the demo app and for screenshots:
/// this phone and an invented nearby phone ("Ana") are two REAL `PairingSession`s, joined by a
/// wire that loses nothing, with a fake proximity that turns "near" after a moment. The screens
/// therefore show the code the session really computes, and every failure path can be shown.
///
/// The real engine does not use this type: it owns one `PairingSession` and a Bluetooth link.
/// It is public only because the demo app is another module (the session itself is not public,
/// so that the app holds no pairing or crypto logic). Nothing here touches a radio.
///
/// Every packet takes `linkDelay` to arrive, as over Bluetooth, so each step stays on screen a moment.
/// Call `tick(now:)` about four times a second; `phase` is what the screen shows after it.
/// Thread-safe: every call takes a lock.
public final class PairingRehearsal: @unchecked Sendable {
    /// How the rehearsal ends.
    public enum Ending: Sendable, Equatable {
        /// The other person confirms a moment after seeing the code; this person confirms too.
        case success
        /// The other person sees different digits and says so: `.failed(.peerSawDifferentCode)`.
        case codesDiffer
        /// The other person never confirms: the 60 s run out, `.failed(.timedOut)`.
        case nobodyConfirms
        /// A third phone is held close at the same time: `.failed(.severalNearby)`.
        case severalPhones
        /// This person says the digits differ, after looking at the code for a moment:
        /// `.failed(.codeRejected)`.
        case thisPersonRejects
    }

    private let lock = NSLock()
    private let ending: Ending
    private let nearAfter: TimeInterval
    private let linkDelay: TimeInterval
    private let me: PairingSession
    private let other: PairingSession
    /// The invented third phone of `.severalPhones`.
    private let third: PairingSession?

    private let myLink = PairingPeer(rawValue: 0xA0)
    private let otherLink = PairingPeer(rawValue: 0xB0)
    private let thirdLink = PairingPeer(rawValue: 0xC0)

    private let startedAt: Date
    private var otherSawCodeAt: Date?
    private var mineSawCodeAt: Date?
    private var otherTapped = false
    private var rejected = false
    private var outcome: PairingOutcome?
    private var inFlight: [Wire] = []

    /// How long the invented person looks at the code before tapping.
    private static let otherReaction: TimeInterval = 3
    /// How long this person looks at the code before saying "different", in `.thisPersonRejects`.
    private static let myReaction: TimeInterval = 2

    /// Opens the mode on both phones at `now`.
    /// - Parameters:
    ///   - role: This phone's role. The invented phone takes the opposite one.
    ///   - invite: The invite of the inviting phone: this phone's own group as inviter, the
    ///     invented phone's group as joiner.
    ///   - myName: This phone's display name.
    ///   - otherName: The invented phone's name.
    ///   - isInGroup: Joiner only: this phone is in a group and will leave it.
    ///   - ending: How it ends.
    ///   - nearAfter: When both phones count as near, after the start.
    ///   - linkDelay: How long each packet takes to arrive.
    public init(
        role: PairingRole,
        invite: GroupInvite,
        myName: String,
        otherName: String,
        isInGroup: Bool,
        ending: Ending,
        nearAfter: TimeInterval = 2,
        linkDelay: TimeInterval = 0.8,
        now: Date
    ) {
        self.ending = ending
        self.nearAfter = nearAfter
        self.linkDelay = linkDelay
        self.startedAt = now
        func mode(_ role: PairingRole, inGroup: Bool) -> PairingSession.Mode {
            role == .inviter ? .inviter(invite: invite) : .joiner(isInGroup: inGroup)
        }
        me = PairingSession(mode: mode(role, inGroup: isInGroup), displayName: myName)
        other = PairingSession(mode: mode(role.opposite, inGroup: false), displayName: otherName)
        third = ending == .severalPhones
            ? PairingSession(mode: mode(role.opposite, inGroup: false), displayName: "Bo")
            : nil
        send(me.start(now: now), from: .me, now: now)
        send(other.start(now: now), from: .other, now: now)
        if let third { send(third.start(now: now), from: .third, now: now) }
    }

    /// What the screen shows.
    public var phase: PairingPhase {
        lock.lock()
        defer { lock.unlock() }
        return me.phase
    }

    /// Moves the rehearsal forward to `now`.
    public func tick(now: Date) {
        lock.lock()
        defer { lock.unlock() }
        deliverDue(now: now)
        if now.timeIntervalSince(startedAt) >= nearAfter {
            // Readings once per tick, as an engine would feed one per second.
            let uwb = PairingProximity.uwb(distanceMeters: 0.1)
            send(me.updateProximity(uwb, peer: otherLink, now: now), from: .me, now: now)
            send(other.updateProximity(uwb, peer: myLink, now: now), from: .other, now: now)
            // A third phone, in the opposite mode, is held close too.
            if third != nil { send(me.updateProximity(uwb, peer: thirdLink, now: now), from: .me, now: now) }
        }
        send(me.tick(now: now), from: .me, now: now)
        send(other.tick(now: now), from: .other, now: now)
        if let third { send(third.tick(now: now), from: .third, now: now) }
        react(now: now)
        if me.phase == .done, outcome == nil { outcome = me.takeOutcome() }
    }

    /// This person tapped "E același cod".
    public func confirm(now: Date) {
        act(now: now) { $0.userConfirmedCode(now: now) }
    }

    /// This person tapped "E alt cod".
    public func reject(now: Date) {
        act(now: now) { $0.userRejectedCode(now: now) }
    }

    /// This person closed the mode.
    public func cancel(now: Date) {
        act(now: now) { $0.cancel(now: now) }
    }

    /// What the finished attempt gives, once: the invite to join with, for a joiner, or the name
    /// of the phone that joined, for an inviter. `nil` before `.done` and after it was taken.
    public func takeOutcome() -> PairingOutcome? {
        lock.lock()
        defer { lock.unlock() }
        defer { outcome = nil }
        return outcome ?? (me.phase == .done ? me.takeOutcome() : nil)
    }

    // MARK: Wire

    private enum Side { case me, other, third }

    private struct Wire {
        var from: Side
        var payload: Data
        var arrivesAt: Date
    }

    private func send(_ outgoing: [PairingOutgoing], from side: Side, now: Date) {
        let arrival = now.addingTimeInterval(linkDelay)
        inFlight += outgoing.map { Wire(from: side, payload: $0.payload, arrivesAt: arrival) }
    }

    private func act(now: Date, _ call: (PairingSession) -> [PairingOutgoing]) {
        lock.lock()
        defer { lock.unlock() }
        send(call(me), from: .me, now: now)
    }

    /// Hands the phones every packet whose time has come.
    private func deliverDue(now: Date) {
        var steps = 0
        while steps < 200, let index = inFlight.firstIndex(where: { $0.arrivesAt <= now }) {
            steps += 1
            let wire = inFlight.remove(at: index)
            switch wire.from {
            case .me:
                send(other.receive(wire.payload, from: myLink, now: now), from: .other, now: now)
            case .other:
                send(me.receive(wire.payload, from: otherLink, now: now), from: .me, now: now)
            case .third:
                send(me.receive(wire.payload, from: thirdLink, now: now), from: .me, now: now)
            }
        }
    }

    /// The invented people: they look at their phone for a moment and then tap.
    private func react(now: Date) {
        if case .showingCode = other.phase { otherSawCodeAt = otherSawCodeAt ?? now }
        if case .showingCode = me.phase { mineSawCodeAt = mineSawCodeAt ?? now }
        if !otherTapped, let seen = otherSawCodeAt, now.timeIntervalSince(seen) >= Self.otherReaction {
            switch ending {
            case .success, .thisPersonRejects:
                otherTapped = true
                send(other.userConfirmedCode(now: now), from: .other, now: now)
            case .codesDiffer:
                otherTapped = true
                send(other.userRejectedCode(now: now), from: .other, now: now)
            case .nobodyConfirms, .severalPhones:
                break
            }
        }
        if ending == .thisPersonRejects, !rejected, let seen = mineSawCodeAt,
           now.timeIntervalSince(seen) >= Self.myReaction {
            rejected = true
            send(me.userRejectedCode(now: now), from: .me, now: now)
        }
    }
}
