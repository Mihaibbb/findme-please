import FriendFinderKit
import Foundation

/// The fake of "Adaugă prin apropiere" and "Intră prin apropiere": a `PairingRehearsal` plays this
/// phone and an invented phone called Ana against each other with the package's real pairing
/// state machine, so the screens show the code the machine computes and each failure can be
/// shown. Proximity turns "near" 2 s after the start. A joiner who finishes joins the demo group,
/// as the engine will do on its own.
extension DemoFriendFinder {
    /// How often the rehearsal moves forward.
    private static let pairingStep: Duration = .milliseconds(250)

    func startPairing(_ role: PairingRole) async {
        let group = currentInvite()
        if role == .inviter, group == nil { return }
        endPairing()
        let rehearsal = PairingRehearsal(
            role: role,
            invite: role == .inviter ? (group ?? Self.demoInvite) : Self.demoInvite,
            myName: displayNameNow,
            otherName: "Ana",
            isInGroup: group != nil,
            ending: pairingEnding,
            now: Date()
        )
        let task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                rehearsal.tick(now: Date())
                let finished = self.publishPairing(of: rehearsal)
                if finished { return }
                try? await Task.sleep(for: Self.pairingStep)
            }
        }
        features.locked {
            $0.pairingRehearsal = rehearsal
            $0.pairingTask = task
            $0.pairing = rehearsal.phase
        }
        features.publish()
    }

    func confirmPairingCode() async {
        guard let rehearsal = features.locked({ $0.pairingRehearsal }) else { return }
        rehearsal.confirm(now: Date())
        _ = publishPairing(of: rehearsal)
    }

    func rejectPairingCode() async {
        guard let rehearsal = features.locked({ $0.pairingRehearsal }) else { return }
        rehearsal.reject(now: Date())
        _ = publishPairing(of: rehearsal)
    }

    func cancelPairing() async {
        endPairing()
        features.publish()
    }

    var pairing: AsyncStream<PairingPhase> { features.stream { $0.pairing } }

    /// Stops the rehearsal that runs, telling the invented phone, and goes back to `.idle`.
    private func endPairing() {
        let old = features.locked { features -> PairingRehearsal? in
            features.pairingTask?.cancel()
            features.pairingTask = nil
            let old = features.pairingRehearsal
            features.pairingRehearsal = nil
            features.pairing = .idle
            return old
        }
        old?.cancel(now: Date())
    }

    /// Publishes the rehearsal's phase. Returns whether it has ended. A finished joiner joins first,
    /// so the group is there when "done" is shown.
    private func publishPairing(of rehearsal: PairingRehearsal) -> Bool {
        let phase = rehearsal.phase
        let finished: Bool
        switch phase {
        case .done, .failed: finished = true
        default: finished = false
        }
        if phase == .done {
            switch rehearsal.takeOutcome() {
            case let .join(invite), let .replaceGroup(invite): try? join(invite)
            case .invited, .none: break
            }
        }
        let current = features.locked { features -> Bool in
            guard features.pairingRehearsal === rehearsal else { return false }
            features.pairing = phase
            return true
        }
        if current { features.publish() }
        return finished
    }
}
