import Foundation

/// The 304-byte limit of an announcement, counted exactly as the package's codec counts it:
/// the text trimmed of surrounding whitespace, cut greedily between `Character`s into slices
/// of at most 76 UTF-8 bytes, and at most 4 slices. A multi-byte character that does not fit
/// at the end of a slice starts the next one, so the bytes left there are lost.
enum AnnouncementBudget {
    static let maximumBytes = 304
    static let sliceBytes = 76
    static let maximumSlices = 4

    static func bytes(_ text: String) -> Int {
        trimmed(text).utf8.count
    }

    /// How many more plain letters (one byte each) fit at the end of the text; negative when
    /// the codec would refuse the text, by about how much it has to be shortened.
    static func remaining(_ text: String) -> Int {
        let slices = sliceSizes(trimmed(text))
        if slices.count > maximumSlices {
            return -slices[maximumSlices...].reduce(0, +)
        }
        guard let last = slices.last else { return maximumBytes }
        return (maximumSlices - slices.count) * sliceBytes + (sliceBytes - last)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The byte size of each slice, cut as `AnnouncementCodec.cut` cuts: between `Character`s,
    /// and between Unicode scalars only for a single `Character` longer than a slice.
    static func sliceSizes(_ text: String) -> [Int] {
        var sizes: [Int] = []
        var current = 0
        func append(_ size: Int) {
            if current + size > sliceBytes {
                sizes.append(current)
                current = 0
            }
            current += size
        }
        for character in text {
            let size = String(character).utf8.count
            if size <= sliceBytes {
                append(size)
            } else {
                for scalar in character.unicodeScalars { append(String(scalar).utf8.count) }
            }
        }
        if current > 0 { sizes.append(current) }
        return sizes
    }
}
