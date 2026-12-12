import Foundation
import os

/// Loggers for the package. Never interpolate a coordinate, a group key or a
/// plaintext packet as `.public`; the default privacy for dynamic strings is private.
enum Log {
    private static let subsystem = "app.findme.FriendFinderKit"

    static let bluetooth = Logger(subsystem: subsystem, category: "bluetooth")
    static let mesh = Logger(subsystem: subsystem, category: "mesh")
    static let transport = Logger(subsystem: subsystem, category: "transport")
    static let engine = Logger(subsystem: subsystem, category: "engine")
    static let location = Logger(subsystem: subsystem, category: "location")
    static let crypto = Logger(subsystem: subsystem, category: "crypto")
}
