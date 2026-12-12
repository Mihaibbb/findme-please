import os

/// Loggers for the Nostr transport. Never log packet bytes or event content.
/// Relay host names, event kinds, counts and relay reason strings may be `.public`.
enum NostrLog {
    private static let subsystem = "app.findme.FriendFinderNostr"

    static let relay = Logger(subsystem: subsystem, category: "relay")
    static let transport = Logger(subsystem: subsystem, category: "transport")
}
