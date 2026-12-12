import Foundation

// Drop Sync on the engine. Everything lives in `DropSyncHub`; the engine only hands it the
// drop frames the mesh accepted, tells it about new neighbours, and lends it the organizer
// credentials when organizer mode is unlocked. See API/DropSync.swift and WIRE_FORMAT §14.
extension FriendFinderEngine: DropSyncing {
    var upcomingDrops: AsyncStream<[Drop]> { dropSync.upcomingDrops }

    var dropAccess: AsyncStream<DropAccess> { dropSync.dropAccess }

    var dropClock: AsyncStream<DropClockSync> { dropSync.dropClock }

    @discardableResult
    func sendDrop(
        fireAt: Date,
        duration: TimeInterval,
        color: DropColor,
        effect: DropEffect,
        message: String
    ) throws -> Drop {
        try dropSync.sendDrop(
            fireAt: fireAt,
            duration: duration,
            color: color,
            effect: effect,
            message: message,
            organizer: organizerCredentialsForDrops()
        )
    }

    func makeDropPass(artistName: String, validFor: TimeInterval) throws -> String {
        try dropSync.makePass(artistName: artistName, validFor: validFor, organizer: organizerCredentialsForDrops())
    }

    func unlockDrops(code: String) -> Bool {
        dropSync.unlock(code: code)
    }

    func lockDrops() {
        dropSync.lock()
    }

    func setDropParticipation(_ takesPart: Bool) {
        dropSync.setParticipation(takesPart)
    }
}
