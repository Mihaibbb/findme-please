import Foundation

// The copy of AnalyticsDataset.swift mentions `Bundle.module`, which only a Swift package has.
// The app has no such module: the shim points it at the app bundle. The phone never calls
// `DemoFileSource(bundled:)` (it reads the JSON by name from the app bundle), so this only has
// to compile.
extension Bundle {
    static var module: Bundle { .main }
}
