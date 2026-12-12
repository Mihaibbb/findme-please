import Foundation

/// Technical details for a debug screen.
public struct Diagnostics: Sendable, Equatable {
    /// One open Bluetooth link.
    public struct Link: Sendable, Equatable, Identifiable {
        /// Which side of the connection this device plays.
        public enum Role: Sendable, Equatable {
            case central, peripheral
        }

        /// Link identifier.
        public let id: String
        /// This device's role on the link.
        public let role: Role
        /// Signal strength in dBm.
        public let rssi: Int?
        /// Bytes per write on this link.
        public let writeLimit: Int?
        /// Hex session of the neighbour, once it said hello.
        public let neighbourSession: String?

        /// Creates a link.
        public init(
            id: String,
            role: Role,
            rssi: Int? = nil,
            writeLimit: Int? = nil,
            neighbourSession: String? = nil
        ) {
            self.id = id
            self.role = role
            self.rssi = rssi
            self.writeLimit = writeLimit
            self.neighbourSession = neighbourSession
        }
    }

    /// Open Bluetooth links.
    public var links: [Link]
    /// Frames sent.
    public var framesSent: Int
    /// Frames received.
    public var framesReceived: Int
    /// Frames relayed for others.
    public var framesRelayed: Int
    /// Frames dropped.
    public var framesDropped: Int
    /// When the last Bluetooth frame arrived.
    public var lastBluetoothFrameAt: Date?
    /// When the last internet packet arrived.
    public var lastInternetPacketAt: Date?
    /// When the last internet publish succeeded.
    public var lastInternetPublishAt: Date?
    /// Description of the last internet error.
    public var lastInternetError: String?
    /// Recent log lines, newest last; never contains coordinates or keys.
    public var recentLog: [String]

    /// Creates diagnostics with empty, zero or nil defaults.
    public init(
        links: [Link] = [],
        framesSent: Int = 0,
        framesReceived: Int = 0,
        framesRelayed: Int = 0,
        framesDropped: Int = 0,
        lastBluetoothFrameAt: Date? = nil,
        lastInternetPacketAt: Date? = nil,
        lastInternetPublishAt: Date? = nil,
        lastInternetError: String? = nil,
        recentLog: [String] = []
    ) {
        self.links = links
        self.framesSent = framesSent
        self.framesReceived = framesReceived
        self.framesRelayed = framesRelayed
        self.framesDropped = framesDropped
        self.lastBluetoothFrameAt = lastBluetoothFrameAt
        self.lastInternetPacketAt = lastInternetPacketAt
        self.lastInternetPublishAt = lastInternetPublishAt
        self.lastInternetError = lastInternetError
        self.recentLog = recentLog
    }
}
