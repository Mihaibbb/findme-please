import Foundation
@testable import FriendFinderKit

enum CryptoFixtures {
    /// Group key `000102…1f`.
    static let groupKey = GroupKey(rawValue: Data(0...31))!

    /// WIRE_FORMAT §9, first position vector (24 bytes).
    static let positionPlaintext = Data(hex: "0101020304050607086b1d37401a7afc9a0f8eee680c5700")

    /// WIRE_FORMAT §9 frame header with `ttl` set to 0, followed by the tag of `groupKey` (30 bytes).
    static let positionAAD = Data(hex: "011000000001a26a1fd27b00003ca1a2a3a4a5a6a7a8" + "607bc2a093c83ad6")
}
