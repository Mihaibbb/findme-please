import CoreBluetooth

/// The GATT identity of the friend-finder mesh. Not shared with Bitchat or any other app.
enum BLEIdentifiers {
    /// The one primary service every phone advertises and scans for.
    static var serviceUUID: CBUUID { CBUUID(string: serviceUUIDString) }
    static let serviceUUIDString = "8542D311-1C42-417A-89DA-20A0E8D22B7E"

    /// The one characteristic frames travel on: centrals write without response,
    /// peripherals notify.
    static var characteristicUUID: CBUUID { CBUUID(string: characteristicUUIDString) }
    static let characteristicUUIDString = "45FD0D4B-D6ED-4B91-BF5E-4770C1B9FE09"

    /// State-restoration identifiers. Changing them orphans restored state.
    static let centralRestoreIdentifier = "app.findme.FriendFinderKit.ble.central"
    static let peripheralRestoreIdentifier = "app.findme.FriendFinderKit.ble.peripheral"
}
