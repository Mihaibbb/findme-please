@preconcurrency import CoreBluetooth
import Foundation
import Testing
@testable import FriendFinderKit

struct BLEPeripheralGATTTests {
    private typealias GATT = BLEPeripheralGATT

    private func ourCharacteristic(
        uuid: CBUUID = BLEIdentifiers.characteristicUUID,
        properties: CBCharacteristicProperties = GATT.characteristicProperties,
        permissions: CBAttributePermissions? = GATT.characteristicPermissions
    ) -> GATT.Characteristic {
        GATT.Characteristic(uuid: uuid, properties: properties, permissions: permissions)
    }

    private func ourService(
        uuid: CBUUID = BLEIdentifiers.serviceUUID,
        isPrimary: Bool = true,
        characteristics: [GATT.Characteristic]? = nil
    ) -> GATT.Service {
        GATT.Service(uuid: uuid, isPrimary: isPrimary, characteristics: characteristics ?? [ourCharacteristic()])
    }

    @Test
    func publishedPropertiesAndPermissionsMatchBitchat() {
        #expect(GATT.characteristicProperties == [.notify, .write, .writeWithoutResponse, .read])
        #expect(GATT.characteristicPermissions == [.readable, .writeable])
    }

    @Test
    func advertisementCarriesOnlyOurServiceUUID() {
        let data = GATT.advertisementData()
        #expect(data.count == 1)
        #expect(data[CBAdvertisementDataLocalNameKey] == nil)
        #expect((data[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) == [BLEIdentifiers.serviceUUID])
    }

    @Test
    func exactTableMatches() {
        #expect(GATT.restoredTableMatches([ourService()]))
    }

    @Test
    func supersetOfFlagsMatchesAsInBitchat() {
        let wider = ourCharacteristic(
            properties: GATT.characteristicProperties.union(.indicate),
            permissions: GATT.characteristicPermissions.union(.readEncryptionRequired)
        )
        #expect(GATT.restoredTableMatches([ourService(characteristics: [wider])]))
    }

    @Test
    func emptyRestoreDoesNotMatch() {
        #expect(!GATT.restoredTableMatches([]))
    }

    @Test
    func extraServiceDoesNotMatch() {
        let other = GATT.Service(uuid: CBUUID(string: "180D"), isPrimary: true, characteristics: [])
        #expect(!GATT.restoredTableMatches([ourService(), other]))
    }

    @Test
    func wrongServiceUUIDDoesNotMatch() {
        #expect(!GATT.restoredTableMatches([ourService(uuid: CBUUID(string: "F47B5E2D-4A9E-4C5A-9B3F-8E1D2C3A4B5C"))]))
    }

    @Test
    func secondaryServiceDoesNotMatch() {
        #expect(!GATT.restoredTableMatches([ourService(isPrimary: false)]))
    }

    @Test
    func wrongCharacteristicCountDoesNotMatch() {
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [])]))
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [ourCharacteristic(), ourCharacteristic()])]))
    }

    @Test
    func wrongCharacteristicUUIDDoesNotMatch() {
        let wrong = ourCharacteristic(uuid: CBUUID(string: "A1B2C3D4-E5F6-4A5B-8C9D-0E1F2A3B4C5D"))
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [wrong])]))
    }

    @Test
    func missingPropertyDoesNotMatch() {
        let missing = ourCharacteristic(properties: [.notify, .writeWithoutResponse, .read])
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [missing])]))
    }

    @Test
    func missingPermissionDoesNotMatch() {
        let missing = ourCharacteristic(permissions: [.readable])
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [missing])]))
    }

    @Test
    func nonMutableCharacteristicDoesNotMatch() {
        let immutable = ourCharacteristic(permissions: nil)
        #expect(!GATT.restoredTableMatches([ourService(characteristics: [immutable])]))
    }

    @Test
    func snapshotOfAMutableServiceMatches() {
        let characteristic = CBMutableCharacteristic(
            type: BLEIdentifiers.characteristicUUID,
            properties: GATT.characteristicProperties,
            value: nil,
            permissions: GATT.characteristicPermissions
        )
        let service = CBMutableService(type: BLEIdentifiers.serviceUUID, primary: true)
        service.characteristics = [characteristic]

        let snapshot = GATT.Service(snapshotOf: service)

        #expect(snapshot == ourService())
        #expect(GATT.restoredTableMatches([snapshot]))
    }
}
