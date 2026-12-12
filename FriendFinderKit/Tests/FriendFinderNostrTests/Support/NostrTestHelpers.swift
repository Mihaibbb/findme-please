import Foundation
@testable import FriendFinderNostr

enum TestRelays {
    static let first = URL(string: "wss://first.example")!
    static let second = URL(string: "wss://second.example")!
    static let third = URL(string: "wss://third.example")!
}

/// A signed event, as another phone would publish it.
func makeSignedEvent(
    key: BitSecp256k1.SchnorrPrivateKey,
    kind: Int = 1401,
    tags: [[String]],
    content: String,
    createdAt: Date
) throws -> NostrEvent {
    let event = NostrEvent(
        pubkey: key.xonlyPublicKey.hexEncodedString(),
        createdAt: createdAt,
        kind: kind,
        tags: tags,
        content: content
    )
    return try event.sign(with: key)
}

/// `["EVENT", <subscription id>, <event>]` as a relay sends it.
func eventFrame(subscriptionId: String, event: NostrEvent) throws -> String {
    "[\"EVENT\",\"\(subscriptionId)\",\(try event.jsonString())]"
}

/// Parses a JSON array frame.
func parseFrame(_ text: String) -> [Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any] ?? []
}

func frameType(_ text: String) -> String? {
    parseFrame(text).first as? String
}

/// The subscription id of a `REQ` or `CLOSE` frame.
func subscriptionId(of text: String) -> String? {
    let array = parseFrame(text)
    return array.count >= 2 ? array[1] as? String : nil
}

/// The filter of a `REQ` frame.
func requestFilter(of text: String) -> [String: Any] {
    let array = parseFrame(text)
    return array.count >= 3 ? array[2] as? [String: Any] ?? [:] : [:]
}

/// The event of an `EVENT` frame sent by the client.
func sentEvent(of text: String) -> [String: Any] {
    let array = parseFrame(text)
    return array.count >= 2 ? array[1] as? [String: Any] ?? [:] : [:]
}

func okFrame(eventId: String, accepted: Bool, reason: String = "") -> String {
    "[\"OK\",\"\(eventId)\",\(accepted),\"\(reason)\"]"
}

func eoseFrame(subscriptionId: String) -> String {
    "[\"EOSE\",\"\(subscriptionId)\"]"
}

struct TestSocketError: Error {}
