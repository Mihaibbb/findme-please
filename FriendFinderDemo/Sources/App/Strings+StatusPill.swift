import Foundation

/// The status pill's texts, kept apart from `Strings.swift`.
extension Strings {
    static let pillInternet = "Internet"
    static let pillNoInternet = "Fără internet"
    static let pillBluetooth = "Bluetooth"
    static let pillBluetoothOff = "Bluetooth oprit"
    static let pillBluetoothMissing = "Fără Bluetooth"
    /// "12 în jur": phones with the app heard nearby.
    static func pillAround(_ count: Int) -> String { "\(count) în jur" }
    static let pillLabel = "Cum ești conectat acum"
}
