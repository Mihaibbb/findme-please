@preconcurrency import CoreBluetooth
import Foundation
import Testing
@testable import FriendFinderKit

struct BLEPeripheralDecisionTests {
    // MARK: Availability

    @Test(arguments: [
        (CBManagerState.poweredOn, LinkLayerAvailability.ready),
        (.poweredOff, .poweredOff),
        (.unauthorized, .unauthorized),
        (.unsupported, .unsupported),
        (.resetting, .unknown),
        (.unknown, .unknown)
    ])
    func stateMapsToAvailability(state: CBManagerState, expected: LinkLayerAvailability) {
        #expect(BLEPeripheralRole.linkAvailability(state: state, authorization: .allowedAlways) == expected)
    }

    @Test(arguments: [CBManagerAuthorization.denied, .restricted])
    func deniedAuthorizationWinsOverUnknownState(authorization: CBManagerAuthorization) {
        #expect(BLEPeripheralRole.linkAvailability(state: .unknown, authorization: authorization) == .unauthorized)
        #expect(BLEPeripheralRole.linkAvailability(state: .resetting, authorization: authorization) == .unauthorized)
    }

    @Test
    func undeterminedAuthorizationKeepsUnknown() {
        #expect(BLEPeripheralRole.linkAvailability(state: .unknown, authorization: .notDetermined) == .unknown)
    }

    @Test
    func definiteStatesIgnoreAuthorization() {
        #expect(BLEPeripheralRole.linkAvailability(state: .poweredOff, authorization: .denied) == .poweredOff)
        #expect(BLEPeripheralRole.linkAvailability(state: .unsupported, authorization: .denied) == .unsupported)
    }

    // MARK: Dropping centrals

    @Test(arguments: [CBManagerState.poweredOff, .unauthorized, .unsupported, .resetting, .unknown])
    func everyStateButPoweredOnDropsAllCentrals(state: CBManagerState) {
        #expect(BLEPeripheralRole.dropsAllCentrals(on: state))
    }

    @Test
    func poweredOnKeepsTheCentrals() {
        #expect(!BLEPeripheralRole.dropsAllCentrals(on: .poweredOn))
    }

    // MARK: poweredOn action

    @Test
    func withoutAPublishedCharacteristicPoweredOnRebuilds() {
        for isAdvertising in [false, true] {
            for count in [0, 2] {
                #expect(
                    BLEPeripheralRole.poweredOnAction(
                        hasPublishedCharacteristic: false,
                        isAdvertising: isAdvertising,
                        subscribedCentralCount: count
                    ) == .rebuildAndAddService
                )
            }
        }
    }

    @Test
    func publishedServiceIsReusedAndAdvertisingStartsOnlyWhenStopped() {
        #expect(
            BLEPeripheralRole.poweredOnAction(
                hasPublishedCharacteristic: true,
                isAdvertising: false,
                subscribedCentralCount: 0
            ) == .reusePublishedService(shouldStartAdvertising: true, shouldOpenSubscribedCentrals: false)
        )
        #expect(
            BLEPeripheralRole.poweredOnAction(
                hasPublishedCharacteristic: true,
                isAdvertising: true,
                subscribedCentralCount: 0
            ) == .reusePublishedService(shouldStartAdvertising: false, shouldOpenSubscribedCentrals: false)
        )
    }

    @Test
    func restoredSubscribersAreOpenedOnReuse() {
        #expect(
            BLEPeripheralRole.poweredOnAction(
                hasPublishedCharacteristic: true,
                isAdvertising: true,
                subscribedCentralCount: 3
            ) == .reusePublishedService(shouldStartAdvertising: false, shouldOpenSubscribedCentrals: true)
        )
    }

    // MARK: Maintenance

    @Test
    func maintenanceRestartsAdvertisingOnlyWhenStoppedAndNobodySubscribed() {
        #expect(BLEPeripheralRole.shouldEnsureAdvertising(
            isStarted: true, isPoweredOn: true, isAdvertising: false, subscribedCentralCount: 0
        ))
        #expect(!BLEPeripheralRole.shouldEnsureAdvertising(
            isStarted: true, isPoweredOn: true, isAdvertising: true, subscribedCentralCount: 0
        ))
        #expect(!BLEPeripheralRole.shouldEnsureAdvertising(
            isStarted: true, isPoweredOn: true, isAdvertising: false, subscribedCentralCount: 1
        ))
        #expect(!BLEPeripheralRole.shouldEnsureAdvertising(
            isStarted: true, isPoweredOn: false, isAdvertising: false, subscribedCentralCount: 0
        ))
        #expect(!BLEPeripheralRole.shouldEnsureAdvertising(
            isStarted: false, isPoweredOn: true, isAdvertising: false, subscribedCentralCount: 0
        ))
    }

    @Test
    func backgroundCatchUpRunsOnlyInBackgroundWhenStale() {
        let last = Date(timeIntervalSince1970: 1_000)
        let interval = BLEConfig.blePeripheralMaintenanceInterval

        #expect(BLEPeripheralRole.shouldRunBackgroundCatchUp(
            isAppActive: false, lastMaintenanceAt: last, now: last.addingTimeInterval(interval), interval: interval
        ))
        #expect(!BLEPeripheralRole.shouldRunBackgroundCatchUp(
            isAppActive: false, lastMaintenanceAt: last, now: last.addingTimeInterval(interval - 0.1), interval: interval
        ))
        #expect(!BLEPeripheralRole.shouldRunBackgroundCatchUp(
            isAppActive: true, lastMaintenanceAt: last, now: last.addingTimeInterval(60), interval: interval
        ))
    }

    // MARK: Link IDs

    @Test
    func linkIDIsPPrefixedCentralIdentifier() throws {
        let id = try #require(UUID(uuidString: "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0"))
        let link = BLEPeripheralRole.linkID(forCentral: id)

        #expect(link.rawValue == "p:0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0")
        #expect(BLEPeripheralRole.centralID(from: link) == id)
    }

    @Test
    func foreignLinkIDsAreNotParsed() {
        let uuid = "0F1E2D3C-4B5A-6978-8796-A5B4C3D2E1F0"
        #expect(BLEPeripheralRole.centralID(from: LinkID(rawValue: "c:" + uuid)) == nil)
        #expect(BLEPeripheralRole.centralID(from: LinkID(rawValue: uuid)) == nil)
        #expect(BLEPeripheralRole.centralID(from: LinkID(rawValue: "p:not-a-uuid")) == nil)
    }
}
