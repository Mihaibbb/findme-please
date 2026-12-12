// Adapted from Bitchat (Unlicense): bitchat/Nostr/NostrWireTypes.swift @ 669d5ea
// Changes: the chat-specific filter factories are replaced by one for group drops;
// tag filters are internal so the relay pool can rewrite `since` on resubscribe;
// tag filter keys are encoded in sorted order so frames are deterministic.

import Foundation

enum NostrRequest: Encodable {
    case event(NostrEvent)
    case subscribe(id: String, filters: [NostrFilter])
    case close(id: String)

    func encode(to encoder: Encoder) throws {
        var container = encoder.unkeyedContainer()

        switch self {
        case .event(let event):
            try container.encode("EVENT")
            try container.encode(event)

        case .subscribe(let id, let filters):
            try container.encode("REQ")
            try container.encode(id)
            for filter in filters {
                try container.encode(filter)
            }

        case .close(let id):
            try container.encode("CLOSE")
            try container.encode(id)
        }
    }

    /// The request as a JSON text frame.
    func jsonString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

struct NostrFilter: Encodable, Sendable, Equatable {
    var ids: [String]?
    var authors: [String]?
    var kinds: [Int]?
    var since: Int?
    var until: Int?
    var limit: Int?

    // Tag filters - stored internally but encoded specially
    var tagFilters: [String: [String]]?

    init() {
        // Default initializer
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: DynamicCodingKey.self)

        // Encode standard fields
        if let ids = ids { try container.encode(ids, forKey: DynamicCodingKey(stringValue: "ids")) }
        if let authors = authors { try container.encode(authors, forKey: DynamicCodingKey(stringValue: "authors")) }
        if let kinds = kinds { try container.encode(kinds, forKey: DynamicCodingKey(stringValue: "kinds")) }
        if let since = since { try container.encode(since, forKey: DynamicCodingKey(stringValue: "since")) }
        if let until = until { try container.encode(until, forKey: DynamicCodingKey(stringValue: "until")) }
        if let limit = limit { try container.encode(limit, forKey: DynamicCodingKey(stringValue: "limit")) }

        // Encode tag filters with # prefix
        if let tagFilters = tagFilters {
            for tag in tagFilters.keys.sorted() {
                try container.encode(tagFilters[tag], forKey: DynamicCodingKey(stringValue: "#\(tag)"))
            }
        }
    }

    /// Packets of one group: events of `kind` tagged `x` with the group tag in hex.
    /// Modelled on Bitchat's `courierDrops(recipientTagsHex:since:limit:)`.
    static func groupDrops(kind: Int, tagHex: String, since: Int) -> NostrFilter {
        var filter = NostrFilter()
        filter.kinds = [kind]
        filter.since = since
        filter.tagFilters = ["x": [tagHex]]
        return filter
    }
}

// Dynamic coding key for tag filters
private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        return nil
    }
}
