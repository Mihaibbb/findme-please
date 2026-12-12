import Foundation
import Testing
@testable import FriendFinderKit

/// Runs a rehearsal in steps of a quarter second, as the demo does, and returns every phase seen.
private func run(
    _ rehearsal: PairingRehearsal, seconds: TimeInterval, from start: Date = pairingStart,
    taps: (TimeInterval, PairingRehearsal, Date) -> Void = { _, _, _ in }
) -> [PairingPhase] {
    var seen: [PairingPhase] = []
    var elapsed = 0.0
    while elapsed <= seconds {
        let now = start.addingTimeInterval(elapsed)
        rehearsal.tick(now: now)
        taps(elapsed, rehearsal, now)
        let phase = rehearsal.phase
        if seen.last != phase { seen.append(phase) }
        elapsed += 0.25
    }
    return seen
}

private func make(
    _ role: PairingRole, ending: PairingRehearsal.Ending, isInGroup: Bool = false
) -> PairingRehearsal {
    PairingRehearsal(
        role: role, invite: pairingInvite(name: "Ana"), myName: "Mihai", otherName: "Ana",
        isInGroup: isInGroup, ending: ending, now: pairingStart
    )
}

/// Taps "E același cod" the first time a code is on screen, after `delay`.
private func tapsConfirmAfter(_ delay: TimeInterval) -> (TimeInterval, PairingRehearsal, Date) -> Void {
    var shownAt: TimeInterval?
    var tapped = false
    return { elapsed, rehearsal, now in
        if case .showingCode = rehearsal.phase { shownAt = shownAt ?? elapsed }
        if !tapped, let shownAt, elapsed - shownAt >= delay {
            tapped = true
            rehearsal.confirm(now: now)
        }
    }
}

@Suite struct PairingRehearsalTests {
    @Test func theInviterSeesTheStepsAndTheJoinerNameWhenBothConfirm() {
        let rehearsal = make(.inviter, ending: .success)
        let phases = run(rehearsal, seconds: 20, taps: tapsConfirmAfter(1))
        #expect(phases.first == .searching)
        #expect(phases.contains(.foundCandidate(name: "Ana")))
        let code = phases.compactMap(\.shownCode).first
        #expect(code?.count == 4 && code?.allSatisfy(\.isNumber) == true)
        #expect(phases.contains(.waitingForOther))
        #expect(phases.last == .done)
        #expect(rehearsal.takeOutcome() == .invited(joinerName: "Ana"))
        #expect(rehearsal.takeOutcome() == nil)
    }

    @Test func theJoinerGetsTheInviteOfTheInvitedPhone() {
        let rehearsal = make(.joiner, ending: .success)
        let phases = run(rehearsal, seconds: 20, taps: tapsConfirmAfter(1))
        #expect(phases.last == .done)
        #expect(rehearsal.takeOutcome() == .join(pairingInvite(name: "Ana")))
    }

    @Test func aJoinerInAGroupReplacesIt() {
        let rehearsal = make(.joiner, ending: .success, isInGroup: true)
        _ = run(rehearsal, seconds: 20, taps: tapsConfirmAfter(1))
        #expect(rehearsal.takeOutcome() == .replaceGroup(pairingInvite(name: "Ana")))
    }

    @Test func nothingHappensBeforeTheTwoPhonesAreNear() {
        let rehearsal = make(.inviter, ending: .success)
        let phases = run(rehearsal, seconds: 1.5)
        #expect(phases == [.searching])
    }

    @Test func differentDigitsOnTheOtherPhoneEndAsPeerSawDifferentCode() {
        let phases = run(make(.inviter, ending: .codesDiffer), seconds: 20)
        #expect(phases.last == .failed(.peerSawDifferentCode))
    }

    @Test func rejectingEndsAsCodeRejected() {
        let phases = run(make(.joiner, ending: .thisPersonRejects), seconds: 20)
        #expect(phases.last == .failed(.codeRejected))
    }

    @Test func aThirdPhoneNearEndsAsSeveralNearby() {
        let phases = run(make(.inviter, ending: .severalPhones), seconds: 20)
        #expect(phases.last == .failed(.severalNearby))
        #expect(!phases.contains { $0.shownCode != nil })
    }

    @Test func noConfirmationEndsAsTimedOutAfterSixtySeconds() {
        let rehearsal = make(.inviter, ending: .nobodyConfirms)
        let early = run(rehearsal, seconds: 58, taps: tapsConfirmAfter(1))
        #expect(early.last == .waitingForOther)
        let late = run(rehearsal, seconds: 4, from: pairingStart.addingTimeInterval(58.25))
        #expect(late.last == .failed(.timedOut))
    }

    @Test func cancelEndsTheAttempt() {
        let rehearsal = make(.inviter, ending: .success)
        _ = run(rehearsal, seconds: 1)
        rehearsal.cancel(now: pairingStart.addingTimeInterval(1))
        #expect(rehearsal.phase == .failed(.cancelled))
    }
}
