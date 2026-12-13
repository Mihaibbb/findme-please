// Copy of Tools/regie/Sources/RegieCore/Analytics/Privacy.swift. Do not edit here: scripts/check-regie-copy.sh compares it.
import Foundation

/// The organizer sees numbers, never persons (DECISIONS 42), and no commercial view shows a
/// count under ten: a cell with 3 people is "sub 10". The rule lives here, applied by the views
/// and by the CSV export whatever the source gave, so a real source cannot bypass it.
public enum Privacy {
    public static let minimumShown = 10
    public static let belowText = "sub 10"

    public static func isShown(_ count: Int) -> Bool { count >= minimumShown }

    /// The count with Romanian thousands dots, or "sub 10".
    public static func text(_ count: Int) -> String {
        isShown(count) ? Format.number(count) : belowText
    }
}

public enum Format {
    private static let romanian = Locale(identifier: "ro_RO")

    /// 2.612: thousands with a dot, as the Romanian reader expects.
    public static func number(_ value: Int) -> String {
        value.formatted(.number.locale(romanian).grouping(.automatic))
    }

    /// 0,74 as "74%".
    public static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    /// One decimal with a comma: "21,4".
    public static func decimal(_ value: Double) -> String {
        value.formatted(.number.locale(romanian).precision(.fractionLength(1)))
    }

    /// Minutes since the start of the festival day (1560 is 02:00 the next night) as "HH:mm".
    public static func clock(_ minute: Int) -> String {
        let wrapped = ((minute % 1440) + 1440) % 1440
        return String(format: "%02d:%02d", wrapped / 60, wrapped % 60)
    }

    public static func hour(_ hour: Int) -> String {
        String(format: "%02d:00", ((hour % 24) + 24) % 24)
    }
}
