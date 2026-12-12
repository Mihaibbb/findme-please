import Foundation

/// The walking-time estimate, kept apart from `Strings.swift`.
extension Strings {
    /// "cam 4 min pe jos": the "cam" says it is an estimate.
    static func walkingEstimate(minutes: Int) -> String { "cam \(minutes) min pe jos" }
}
