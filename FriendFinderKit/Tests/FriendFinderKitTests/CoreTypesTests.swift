import Foundation
import Testing
@testable import FriendFinderKit

@Suite struct CoreTypesTests {
    @Test func friendIDRoundTripsThroughBytes() {
        let id = FriendID(rawValue: 0x0102_0304_0506_0708)
        #expect(id.bytes == Data([1, 2, 3, 4, 5, 6, 7, 8]))
        #expect(FriendID(bytes: id.bytes) == id)
        #expect(id.description == "0102030405060708")
    }

    @Test func friendIDRejectsWrongLength() {
        #expect(FriendID(bytes: Data([1, 2, 3])) == nil)
        #expect(FriendID(bytes: Data(count: 9)) == nil)
    }

    @Test func groupTagHexIsZeroPadded() {
        let tag = GroupTag(rawValue: 0xAB)
        #expect(tag.hexString == "00000000000000ab")
        #expect(GroupTag(bytes: tag.bytes) == tag)
    }
}
