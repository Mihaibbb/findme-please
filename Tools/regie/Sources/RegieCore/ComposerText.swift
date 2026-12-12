import Foundation

// The composer: kinds, validities, the four ready-made announcements and the draft.
//
// COPIED logic from the phone app (branch `organizer-programme`, pull request #11):
// `AnnouncementValidity` and `AnnouncementBudget` from `Organizer/OrganizerModel.swift` (the slice-based budget of main),
// `OrganizerPreset` and the draft accessors of `Organizer/OrganizerPresets.swift`. KEEP THEM IN
// STEP: the Regie must offer the same presets (text, kind, validity) and send the same text.

/// The raw values of FriendFinderKit's `AnnouncementKind` (this module does not import the
/// engine; the app target maps them back with `AnnouncementKind(rawValue:)`).
public enum AnnouncementKindValue {
    public static let information: UInt8 = 0
    public static let scheduleChange: UInt8 = 1
    public static let weather: UInt8 = 2
    public static let urgent: UInt8 = 3
    public static let all: [UInt8] = [information, scheduleChange, weather, urgent]
}

/// How long an announcement stays shown, as offered in the composer.
public enum AnnouncementValidity: Int, Hashable, CaseIterable, Identifiable, Sendable {
    case halfHour = 30
    case hour = 60
    case threeHours = 180
    case twelveHours = 720

    public var minutes: Int { rawValue }
    public var id: Int { rawValue }
}

/// The 304-byte limit of an announcement, counted exactly as the package's codec counts it:
/// the text trimmed of surrounding whitespace, cut greedily between `Character`s into slices
/// of at most 76 UTF-8 bytes, and at most 4 slices. A multi-byte character that does not fit
/// at the end of a slice starts the next one, so the bytes left there are lost.
///
/// COPIED from `AnnouncementBudget` in the phone app (`Organizer/OrganizerModel.swift`), which
/// mirrors `AnnouncementCodec.cut`. KEEP THE THREE IN STEP.
public enum AnnouncementBudget {
    public static let maximumBytes = 304
    public static let sliceBytes = 76
    public static let maximumSlices = 4

    /// Plain UTF-8 bytes of the trimmed text (what the counter shows).
    public static func bytes(_ text: String) -> Int {
        trimmed(text).utf8.count
    }

    /// How many more plain letters (one byte each) fit at the end of the text; negative when
    /// the codec would refuse the text, by about how much it has to be shortened.
    public static func remaining(_ text: String) -> Int {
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
    public static func sliceSizes(_ text: String) -> [Int] {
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

/// The ready-made announcements at the top of the composer. Each only fills the composer;
/// nothing is sent until the organizer presses "Trimite".
public enum OrganizerPreset: String, CaseIterable, Identifiable, Sendable {
    case scheduleChange
    case weather
    case lostChild
    case information

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .scheduleChange: OrganizerSentences.presetScheduleChange
        case .weather: OrganizerSentences.presetWeather
        case .lostChild: OrganizerSentences.presetLostChild
        case .information: OrganizerSentences.presetInformation
        }
    }

    public var kind: UInt8 {
        switch self {
        case .scheduleChange: AnnouncementKindValue.scheduleChange
        case .weather: AnnouncementKindValue.weather
        case .lostChild: AnnouncementKindValue.urgent
        case .information: AnnouncementKindValue.information
        }
    }

    /// A programme change lasts the night; a storm or a lost child is news for an hour.
    public var validity: AnnouncementValidity {
        switch self {
        case .scheduleChange: .twelveHours
        case .weather, .lostChild: .hour
        case .information: .threeHours
        }
    }

    /// The default text; `nil` for the programme change, which is written in the "Program"
    /// section.
    public var text: String? {
        switch self {
        case .scheduleChange: nil
        case .weather: OrganizerSentences.presetWeatherText
        case .lostChild: OrganizerSentences.presetLostChildText
        case .information: OrganizerSentences.presetInformationText
        }
    }
}

/// The draft in the composer. As on the phone, it stays one string, `text`, which is what is
/// sent and what the 4-slice budget counts whole, machine line and newline included; the
/// accessors only split it for the screen.
public struct ComposerDraft: Equatable, Sendable {
    public var kind: UInt8 = AnnouncementKindValue.information
    public var validity: AnnouncementValidity = .hour
    public var text: String = ""

    public init() {}

    /// The machine line the draft starts with, while the kind is a programme change; `nil`
    /// for every other draft.
    public var programmeLine: String? {
        guard kind == AnnouncementKindValue.scheduleChange else { return nil }
        return ProgrammeEncoder.leadingMachineLine(of: text)
    }

    /// The part of the draft the organizer edits: after the machine line when there is one,
    /// otherwise the whole draft.
    public var humanText: String {
        get {
            guard programmeLine != nil else { return text }
            guard let newline = text.firstIndex(of: "\n") else { return "" }
            return String(text[text.index(after: newline)...])
        }
        set {
            guard let line = programmeLine else {
                text = newValue
                return
            }
            text = line + "\n" + newValue
        }
    }

    /// UTF-8 bytes of the whole text (trimmed), as the counter shows them.
    public var bytes: Int { AnnouncementBudget.bytes(text) }

    /// Plain letters that still fit, counted in the codec's slices; negative when too long.
    public var remaining: Int { AnnouncementBudget.remaining(text) }

    public var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && AnnouncementBudget.remaining(text) >= 0
    }

    /// Fills the draft with `preset`; the programme change is filled by `useProgrammeChange`.
    public mutating func apply(_ preset: OrganizerPreset) {
        guard let presetText = preset.text else { return }
        kind = preset.kind
        validity = preset.validity
        text = presetText
    }

    /// Fills the draft with a programme change: machine line, newline, human text.
    public mutating func useProgrammeChange(machineLine: String, humanText: String) {
        kind = OrganizerPreset.scheduleChange.kind
        validity = OrganizerPreset.scheduleChange.validity
        text = ProgrammeEncoder.announcementText(machineLine: machineLine, humanText: humanText)
    }

    /// Keeps the human text as an ordinary schedule-change announcement, without the line.
    public mutating func removeProgrammeLine() {
        guard programmeLine != nil else { return }
        text = humanText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
