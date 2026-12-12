import Foundation
@testable import FriendFinderKit

extension Data {
    /// Parses lowercase or uppercase hex; traps on malformed input (test fixtures only).
    init(hex: String) {
        let digits = Array(hex.utf8)
        precondition(digits.count % 2 == 0, "odd hex length")
        var bytes = [UInt8]()
        bytes.reserveCapacity(digits.count / 2)
        var index = 0
        while index < digits.count {
            guard let byte = UInt8(String(decoding: digits[index..<index + 2], as: UTF8.self), radix: 16) else {
                preconditionFailure("bad hex digit")
            }
            bytes.append(byte)
            index += 2
        }
        self.init(bytes)
    }

    var hex: String { map { String(format: "%02x", $0) }.joined() }

    /// The same bytes as a slice whose `startIndex` is not 0.
    var offsetSlice: Data {
        let padded = Data([0xEE, 0xEE, 0xEE]) + self
        return padded[padded.startIndex + 3..<padded.endIndex]
    }
}

enum CryptoFixtures {
    /// Group key `000102…1f`.
    static let groupKey = GroupKey(rawValue: Data(0...31))!

    /// WIRE_FORMAT §9, first position vector (24 bytes).
    static let positionPlaintext = Data(hex: "0101020304050607086b1d37401a7afc9a0f8eee680c5700")

    /// WIRE_FORMAT §9 frame header with `ttl` set to 0, followed by the tag of `groupKey` (30 bytes).
    static let positionAAD = Data(hex: "011000000001a26a1fd27b00003ca1a2a3a4a5a6a7a8" + "607bc2a093c83ad6")
}
