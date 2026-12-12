import Foundation
import Testing
@testable import FriendFinderNostr

@Suite struct NostrEventTests {
    /// The expected id was computed once, outside this code, with Python 3:
    /// `hashlib.sha256(json.dumps([0, pubkey, created_at, kind, tags, content],
    /// separators=(",", ":"), ensure_ascii=False).encode()).hexdigest()`.
    @Test func idMatchesAnIndependentlyComputedDigest() {
        let event = NostrEvent(
            pubkey: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798",
            createdAt: Date(timeIntervalSince1970: 1_765_500_000),
            kind: 1401,
            tags: [["x", "0123456789abcdef"], ["expiration", "1765500600"]],
            content: "AAEC/+8=\"q\\\n"
        )
        let (id, digest) = event.calculateEventId()
        #expect(id == "88475fa0253ec3300ea606b1fea782e49a67373479c955d89d3cb6840af4d4c3")
        #expect(digest.count == 32)
    }

    @Test func signThenVerify() throws {
        let key = try BitSecp256k1.SchnorrPrivateKey()
        let event = try makeSignedEvent(
            key: key,
            tags: [["x", "0123456789abcdef"]],
            content: Data([1, 2, 3]).base64EncodedString(),
            createdAt: Date(timeIntervalSince1970: 1_765_500_000)
        )
        #expect(event.id.count == 64)
        #expect(event.sig?.count == 128)
        #expect(event.isValidSignature())
    }

    @Test func changedContentFailsVerification() throws {
        let key = try BitSecp256k1.SchnorrPrivateKey()
        let event = try makeSignedEvent(
            key: key,
            tags: [["x", "0123456789abcdef"]],
            content: "AQID",
            createdAt: Date(timeIntervalSince1970: 1_765_500_000)
        )
        var dict = try #require(
            JSONSerialization.jsonObject(with: Data(event.jsonString().utf8)) as? [String: Any]
        )
        dict["content"] = "AQIE"
        let tampered = try NostrEvent(from: dict)
        #expect(!tampered.isValidSignature())

        var wrongId = event
        wrongId.id = String(repeating: "0", count: 64)
        #expect(!wrongId.isValidSignature())
    }

    @Test func encodesTagFiltersWithHashPrefix() throws {
        let filter = NostrFilter.groupDrops(kind: 1401, tagHex: "0123456789abcdef", since: 1_765_499_000)
        let frame = try NostrRequest.subscribe(id: "s1", filters: [filter]).jsonString()
        #expect(frame == ##"["REQ","s1",{"#x":["0123456789abcdef"],"kinds":[1401],"since":1765499000}]"##)
    }
}
