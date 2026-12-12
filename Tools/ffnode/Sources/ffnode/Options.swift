import Foundation

/// The parsed command line.
struct Options {
    enum GroupAction {
        case create
        case join(String)
        /// Use the group in the state file, if any.
        case stored
    }

    enum Internet: String {
        case none
        /// Public Nostr relays (`NostrInternetTransport`).
        case nostr
        /// Our own backend (`HTTPInternetTransport` and `HTTPCrowdService`), set by `--backend`.
        case backend
    }

    var name = ""
    var group = GroupAction.stored
    /// Default: a public square in Bucharest.
    var latitude = 44.4268
    var longitude = 26.1025
    var duration: TimeInterval?
    var statePath: String?
    var pauseAfter: TimeInterval?
    /// A gap between accepted packets longer than this counts as a quiet period.
    var quietMillis = 10_000
    var internet = Internet.none
    /// False with `--no-bluetooth`: the engine gets a link layer that never has links.
    var bluetooth = true
    /// Ping every known friend this often.
    var pingEvery: TimeInterval?
    /// With `--backend`: the backend's base URL (packets and crowd counts).
    var backendURL: URL?
    /// Sent as `X-FF-Key` when set.
    var backendKey: String?
    /// `--crowd-share`: turn crowd sharing on (off otherwise, whatever the state file says).
    var crowdShare = false
    /// `--organizer-pubkey`: the organizer public key in the configuration (64 hex characters).
    var organizerPublicKeyHex: String?
    /// `--organizer-code`: unlock organizer mode with this code. A secret: never printed.
    var organizerCode: String?
    /// `--announce`: send this announcement (needs `--organizer-code`).
    var announceText: String?
    var announceAfter: TimeInterval = 10
    var announceKind: UInt8 = 0
    /// `--announce-valid`: minutes the announcement stays valid.
    var announceValidMinutes = 30
    /// `--show-text`: print the text of received announcements (test data only).
    var showText = false

    static let usage = """
    usage: ffnode run --name <text> (--create | --join <ffk1:...>) [--lat <deg> --lon <deg>]
                      [--duration <seconds>] [--state <file>] [--pause-after <seconds>] [--quiet-ms <n>]
                      [--internet nostr|none] [--no-bluetooth] [--ping-every <seconds>]
                      [--backend <base URL> [--backend-key <text>]] [--crowd-share]
                      [--organizer-pubkey <hex>] [--organizer-code <text>]
                      [--announce <text> [--announce-after <seconds>] [--announce-kind 0-3]
                       [--announce-valid <minutes>]] [--show-text]
      --create / --join may be left out when --state names a file that already holds a group.
      --backend replaces --internet: give one or the other.
      --organizer-code without --organizer-pubkey uses the code's own public key.
    """

    struct ParseError: Error {
        let message: String
    }

    static func parse(_ arguments: [String]) throws -> Options {
        var args = arguments[...]
        guard args.popFirst() == "run" else { throw ParseError(message: "the first argument must be 'run'") }
        var options = Options()
        var sawCreate = false
        var joinText: String?
        var sawName = false
        var sawInternet = false

        func value(for flag: String) throws -> String {
            guard let next = args.popFirst() else { throw ParseError(message: "\(flag) needs a value") }
            return next
        }
        func number(for flag: String) throws -> Double {
            let text = try value(for: flag)
            guard let parsed = Double(text), parsed.isFinite else {
                throw ParseError(message: "\(flag) needs a number")
            }
            return parsed
        }

        while let flag = args.popFirst() {
            switch flag {
            case "--name":
                options.name = try value(for: flag)
                sawName = true
            case "--create":
                sawCreate = true
            case "--join":
                joinText = try value(for: flag)
            case "--lat":
                options.latitude = try number(for: flag)
                guard (-90...90).contains(options.latitude) else { throw ParseError(message: "--lat out of range") }
            case "--lon":
                options.longitude = try number(for: flag)
                guard (-180...180).contains(options.longitude) else { throw ParseError(message: "--lon out of range") }
            case "--duration":
                let seconds = try number(for: flag)
                guard seconds > 0 else { throw ParseError(message: "--duration must be positive") }
                options.duration = seconds
            case "--state":
                options.statePath = try value(for: flag)
            case "--pause-after":
                let seconds = try number(for: flag)
                guard seconds >= 0 else { throw ParseError(message: "--pause-after must not be negative") }
                options.pauseAfter = seconds
            case "--quiet-ms":
                guard let millis = Int(try value(for: flag)), millis > 0 else {
                    throw ParseError(message: "--quiet-ms needs a positive integer")
                }
                options.quietMillis = millis
            case "--internet":
                guard let internet = Internet(rawValue: try value(for: flag)), internet != .backend else {
                    throw ParseError(message: "--internet needs nostr or none")
                }
                options.internet = internet
                sawInternet = true
            case "--no-bluetooth":
                options.bluetooth = false
            case "--backend":
                let text = try value(for: flag)
                guard let url = URL(string: text),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                      url.host?.isEmpty == false else {
                    throw ParseError(message: "--backend needs an http or https URL with a host")
                }
                options.backendURL = url
            case "--backend-key":
                let key = try value(for: flag)
                guard !key.isEmpty else { throw ParseError(message: "--backend-key must not be empty") }
                options.backendKey = key
            case "--crowd-share":
                options.crowdShare = true
            case "--organizer-pubkey":
                let hex = try value(for: flag)
                guard hex.utf8.count == 64, hex.allSatisfy(\.isHexDigit) else {
                    throw ParseError(message: "--organizer-pubkey needs 64 hex characters")
                }
                options.organizerPublicKeyHex = hex.lowercased()
            case "--organizer-code":
                let code = try value(for: flag)
                guard !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ParseError(message: "--organizer-code must not be empty")
                }
                options.organizerCode = code
            case "--announce":
                let text = try value(for: flag)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 304 else {
                    throw ParseError(message: "--announce needs 1 to 304 bytes of text")
                }
                options.announceText = text
            case "--announce-after":
                let seconds = try number(for: flag)
                guard seconds >= 0 else { throw ParseError(message: "--announce-after must not be negative") }
                options.announceAfter = seconds
            case "--announce-kind":
                guard let kind = UInt8(try value(for: flag)), kind <= 3 else {
                    throw ParseError(message: "--announce-kind needs 0, 1, 2 or 3")
                }
                options.announceKind = kind
            case "--announce-valid":
                guard let minutes = Int(try value(for: flag)), (1...1440).contains(minutes) else {
                    throw ParseError(message: "--announce-valid needs 1 to 1440 minutes")
                }
                options.announceValidMinutes = minutes
            case "--show-text":
                options.showText = true
            case "--ping-every":
                let seconds = try number(for: flag)
                guard seconds >= 1 else { throw ParseError(message: "--ping-every must be at least 1") }
                options.pingEvery = seconds
            default:
                throw ParseError(message: "unknown argument")
            }
        }

        guard sawName else { throw ParseError(message: "--name is required") }
        if options.announceText != nil, options.organizerCode == nil {
            throw ParseError(message: "--announce needs --organizer-code")
        }
        if options.backendURL != nil {
            guard !sawInternet else { throw ParseError(message: "give --backend or --internet, not both") }
            options.internet = .backend
        } else if options.backendKey != nil {
            throw ParseError(message: "--backend-key needs --backend")
        }
        switch (sawCreate, joinText) {
        case (true, .some):
            throw ParseError(message: "give --create or --join, not both")
        case (true, nil):
            options.group = .create
        case (false, .some(let text)):
            guard text.hasPrefix("ffk1:") else { throw ParseError(message: "--join needs invite text starting with ffk1:") }
            options.group = .join(text)
        case (false, nil):
            guard options.statePath != nil else {
                throw ParseError(message: "give --create or --join (or --state with a stored group)")
            }
            options.group = .stored
        }
        return options
    }
}
