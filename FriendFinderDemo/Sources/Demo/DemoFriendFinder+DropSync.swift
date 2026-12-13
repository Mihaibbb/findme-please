import FriendFinderKit
import Foundation

/// Drop Sync for the demo and the previews: no mesh, no signatures. A drop sent here goes to this
/// phone's own list (so the phone lights up like the others would) and leaves it when it ends;
/// the rules are the real ones (`DropRules`), so the screens refuse what the engine would refuse.
/// A DJ code made here is a fake that only this stand-in accepts; it reveals no key.
extension DemoFriendFinder: DropSyncing {
    private static let demoCodePrefix = "ffdj1:demo."

    var upcomingDrops: AsyncStream<[Drop]> { features.stream { $0.drops } }
    var dropAccess: AsyncStream<DropAccess> { features.stream { $0.dropAccess } }
    var dropClock: AsyncStream<DropClockSync> { AsyncStream { $0.yield(DropClockSync(offset: 0.012, neighbours: 3)) } }

    @discardableResult
    func sendDrop(
        fireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String
    ) throws -> Drop {
        let now = Date()
        let isOrganizer = isOrganizerNow
        let pass = features.locked { $0.dropAccess }
        guard isOrganizer || pass.hasValidPass(at: now) else { throw DropError.notAllowed }
        let lead = fireAt.timeIntervalSince(now)
        let longest = isOrganizer ? DropRules.maximumLead : 600
        guard lead >= DropRules.minimumLead, lead <= longest else { throw DropError.invalidTime }
        guard DropRules.durationRange.contains(duration) else { throw DropError.invalidDuration }
        guard message.utf8.count <= DropRules.maxMessageBytes else { throw DropError.messageTooLong }
        let drop = Drop(
            id: UInt64.random(in: 1...UInt64.max), sentAt: now, fireAt: fireAt, duration: duration,
            color: color, effect: effect, message: message,
            signer: isOrganizer ? .organizer : .artist(name: pass.artistName ?? "")
        )
        let tooClose = features.locked { features in
            features.drops.contains { held in
                drop.fireAt < held.endsAt.addingTimeInterval(DropRules.minimumGap)
                    && held.fireAt < drop.endsAt.addingTimeInterval(DropRules.minimumGap)
            }
        }
        guard !tooClose else { throw DropError.tooClose }
        features.locked { $0.drops = ($0.drops + [drop]).sorted { $0.fireAt < $1.fireAt } }
        features.publish()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, drop.endsAt.timeIntervalSinceNow) + 0.5))
            self?.features.locked { $0.drops.removeAll { $0.id == drop.id } }
            self?.features.publish()
        }
        return drop
    }

    func makeDropPass(artistName: String, validFor: TimeInterval) throws -> String {
        guard isOrganizerNow else { throw DropError.notAllowed }
        guard DropRules.passValidityRange.contains(validFor),
              artistName.utf8.count <= DropRules.maxArtistNameBytes else { throw DropError.invalidPass }
        let until = Int(Date().addingTimeInterval(validFor).timeIntervalSince1970)
        let name = Data(artistName.utf8).base64EncodedString()
        return "\(Self.demoCodePrefix)\(until).\(name)"
    }

    func unlockDrops(code: String) -> Bool {
        let text = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix(Self.demoCodePrefix) else { return false }
        let parts = text.dropFirst(Self.demoCodePrefix.count).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let seconds = TimeInterval(parts[0]) else { return false }
        let until = Date(timeIntervalSince1970: seconds)
        guard until > Date() else { return false }
        let name = Data(base64Encoded: String(parts[1])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        features.locked { $0.dropAccess = DropAccess(artistName: name, passValidUntil: until) }
        features.publish()
        return true
    }

    func lockDrops() {
        features.locked { $0.dropAccess = DropAccess() }
        features.publish()
    }

    func setDropParticipation(_ takesPart: Bool) {}
}
