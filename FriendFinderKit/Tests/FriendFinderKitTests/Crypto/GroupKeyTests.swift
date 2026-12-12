import CryptoKit
import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct GroupKeyTests {
    @Test func generatedKeysAre32BytesAndDistinct() {
        let first = GroupKey.generate()
        let second = GroupKey.generate()
        #expect(first.rawValue.count == GroupKey.byteCount)
        #expect(second.rawValue.count == GroupKey.byteCount)
        #expect(first != second)
    }

    @Test func rawValueMustBe32Bytes() {
        #expect(GroupKey(rawValue: Data()) == nil)
        #expect(GroupKey(rawValue: Data(count: 31)) == nil)
        #expect(GroupKey(rawValue: Data(count: 33)) == nil)
        #expect(GroupKey(rawValue: Data(count: 32)) != nil)
    }

    @Test func sliceRawValueIsRebased() throws {
        let key = try #require(GroupKey(rawValue: Data(0...31).offsetSlice))
        #expect(key.rawValue.startIndex == 0)
        #expect(key == CryptoFixtures.groupKey)
    }

    @Test func derivationIsStableForAKey() {
        let key = GroupKey.generate()
        let copy = GroupKey(rawValue: key.rawValue)!
        #expect(key.tag == copy.tag)
        #expect(key.encryptionKey == copy.encryptionKey)
        #expect(key.encryptionKey.bitCount == 256)
    }

    @Test func derivationDiffersBetweenKeys() {
        let first = GroupKey.generate()
        let second = GroupKey.generate()
        #expect(first.tag != second.tag)
        #expect(first.encryptionKey != second.encryptionKey)
    }

    @Test func tagIsNotAPrefixOfTheEncryptionKey() {
        for key in [CryptoFixtures.groupKey, GroupKey.generate()] {
            let encryption = key.encryptionKey.withUnsafeBytes { Data($0) }
            #expect(encryption.prefix(GroupTag.byteCount) != key.tag.bytes)
        }
    }

    /// Expected values computed independently of CryptoKit (RFC 5869 with Python `hmac`/`hashlib`).
    @Test func hkdfKnownAnswers() {
        let key = CryptoFixtures.groupKey
        #expect(key.tag.hexString == "607bc2a093c83ad6")
        #expect(key.encryptionKey.withUnsafeBytes { Data($0) }.hex
            == "8c84e8a805268c9df2ea8e49bb2f1b3e2e5f542a1498009d29b5363ccce340b9")
    }

    @Test func descriptionIsRedacted() {
        let key = CryptoFixtures.groupKey
        let rawHex = key.rawValue.hex
        let texts = [String(describing: key), String(reflecting: key), "\(key)", dumped(key)]
        for text in texts {
            #expect(!text.contains(rawHex))
            #expect(!text.contains("000102"))
            #expect(!text.contains("bytes"))
        }
    }

    private func dumped(_ key: GroupKey) -> String {
        var output = ""
        dump(key, to: &output)
        return output
    }
}
