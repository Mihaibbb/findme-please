import CoreBluetooth
import Foundation
import Testing
@testable import FriendFinderKit

struct BLECentralLinkMachineTests {
    private typealias Machine = BLECentralLinkMachine

    @Test func happyPathFollowsBitchatCallOrderAndOpensOnConfirmedNotify() {
        var phase = BLECentralLinkPhase.connecting
        var commands: [BLECentralLinkCommand] = []

        for input: BLECentralLinkInput in [
            .didConnect,
            .servicesDiscovered(.found),
            .characteristicsDiscovered(.found(supportsNotify: true)),
            .notificationStateUpdated(isNotifying: true, failed: false),
        ] {
            let transition = Machine.next(from: phase, on: input)
            phase = transition.phase
            commands += transition.commands
        }

        #expect(phase == .open)
        #expect(commands == [
            .discoverServices,
            .discoverCharacteristics,
            .storeCharacteristic,
            .subscribe,
            .emitOpened,
        ])
    }

    @Test func noLinkOpensBeforeNotifyIsConfirmed() {
        for phase: BLECentralLinkPhase in [.connecting, .restoredConnected, .discoveringServices, .discoveringCharacteristics, .subscribing, .unusable] {
            #expect(!Machine.deliversNotifications(in: phase))
            #expect(!phase.isOpen)
        }
        #expect(Machine.deliversNotifications(in: .open))
    }

    @Test func notifyConfirmationOutsideSubscribingDoesNotOpen() {
        for phase: BLECentralLinkPhase in [.connecting, .restoredConnected, .discoveringServices, .discoveringCharacteristics, .unusable] {
            let transition = Machine.next(from: phase, on: .notificationStateUpdated(isNotifying: true, failed: false))
            #expect(transition.phase == phase)
            #expect(transition.commands.isEmpty)
        }
    }

    @Test func repeatedNotifyConfirmationOnOpenLinkIsIdempotent() {
        let transition = Machine.next(from: .open, on: .notificationStateUpdated(isNotifying: true, failed: false))
        #expect(transition == BLECentralLinkTransition(phase: .open, commands: []))
    }

    @Test func serviceDiscoveryFailureRetriesAfterBitchatDelay() {
        let transition = Machine.next(from: .discoveringServices, on: .servicesDiscovered(.failed))
        #expect(transition.phase == .discoveringServices)
        #expect(transition.commands == [.retryDiscoverServices(after: 0.5)])
        #expect(BLEConfig.bleServiceDiscoveryRetryDelaySeconds == 0.5)
    }

    @Test func missingServiceDisconnectsAndEmptyServicesWait() {
        #expect(Machine.next(from: .discoveringServices, on: .servicesDiscovered(.serviceMissing)).commands == [.cancelConnection])
        let empty = Machine.next(from: .discoveringServices, on: .servicesDiscovered(.noServices))
        #expect(empty == BLECentralLinkTransition(phase: .discoveringServices, commands: []))
    }

    @Test func characteristicFailuresKeepTheLinkWaitingAsInBitchat() {
        for result: BLECentralCharacteristicDiscovery in [.failed, .characteristicMissing] {
            let transition = Machine.next(from: .discoveringCharacteristics, on: .characteristicsDiscovered(result))
            #expect(transition == BLECentralLinkTransition(phase: .discoveringCharacteristics, commands: []))
        }
    }

    @Test func characteristicWithoutNotifyIsStoredButNeverOpens() {
        let transition = Machine.next(from: .discoveringCharacteristics, on: .characteristicsDiscovered(.found(supportsNotify: false)))
        #expect(transition == BLECentralLinkTransition(phase: .unusable, commands: [.storeCharacteristic]))
    }

    @Test func notifyErrorLeavesPhaseUnchanged() {
        let transition = Machine.next(from: .subscribing, on: .notificationStateUpdated(isNotifying: false, failed: true))
        #expect(transition == BLECentralLinkTransition(phase: .subscribing, commands: []))
        let onOpen = Machine.next(from: .open, on: .notificationStateUpdated(isNotifying: true, failed: true))
        #expect(onOpen == BLECentralLinkTransition(phase: .open, commands: []))
    }

    @Test func notifyTurningOffClosesAnOpenLink() {
        let transition = Machine.next(from: .open, on: .notificationStateUpdated(isNotifying: false, failed: false))
        #expect(transition == BLECentralLinkTransition(phase: .unusable, commands: [.emitClosed]))

        let whileSubscribing = Machine.next(from: .subscribing, on: .notificationStateUpdated(isNotifying: false, failed: false))
        #expect(whileSubscribing == BLECentralLinkTransition(phase: .unusable, commands: []))
    }

    @Test func invalidatedServiceClosesThenRediscovers() {
        let transition = Machine.next(from: .open, on: .servicesModified(affectsOurService: true))
        #expect(transition.phase == .discoveringServices)
        #expect(transition.commands == [.emitClosed, .forgetCharacteristic, .discoverServices])

        let notOpen = Machine.next(from: .subscribing, on: .servicesModified(affectsOurService: true))
        #expect(notOpen.commands == [.forgetCharacteristic, .discoverServices])

        let unrelated = Machine.next(from: .open, on: .servicesModified(affectsOurService: false))
        #expect(unrelated == BLECentralLinkTransition(phase: .open, commands: []))

        let connecting = Machine.next(from: .connecting, on: .servicesModified(affectsOurService: true))
        #expect(connecting == BLECentralLinkTransition(phase: .connecting, commands: []))
    }

    @Test func poweredOnRediscoversOnlyLinksWithoutACharacteristic() {
        for phase: BLECentralLinkPhase in [.restoredConnected, .discoveringServices, .discoveringCharacteristics] {
            let transition = Machine.next(from: phase, on: .poweredOn)
            #expect(transition == BLECentralLinkTransition(phase: .discoveringServices, commands: [.discoverServices]))
        }
        for phase: BLECentralLinkPhase in [.connecting, .subscribing, .open, .unusable] {
            let transition = Machine.next(from: phase, on: .poweredOn)
            #expect(transition == BLECentralLinkTransition(phase: phase, commands: []))
        }
    }

    @Test func restoredLinkReopensAfterRediscoveryAndSubscribe() {
        var phase = BLECentralLinkPhase.restoredConnected
        var commands: [BLECentralLinkCommand] = []
        for input: BLECentralLinkInput in [
            .poweredOn,
            .servicesDiscovered(.found),
            .characteristicsDiscovered(.found(supportsNotify: true)),
            .notificationStateUpdated(isNotifying: true, failed: false),
        ] {
            let transition = Machine.next(from: phase, on: input)
            phase = transition.phase
            commands += transition.commands
        }
        #expect(phase == .open)
        #expect(commands.last == .emitOpened)
        #expect(commands.filter { $0 == .emitOpened }.count == 1)
    }

    @Test func connectOnAnOpenLinkClosesItFirst() {
        let transition = Machine.next(from: .open, on: .didConnect)
        #expect(transition.commands == [.emitClosed, .discoverServices])
        #expect(transition.phase == .discoveringServices)
    }

    @Test func phaseFlagsMatchBitchatConnectingConnectedBooleans() {
        #expect(BLECentralLinkPhase.connecting.isConnecting)
        #expect(!BLECentralLinkPhase.connecting.isConnected)
        for phase: BLECentralLinkPhase in [.restoredConnected, .discoveringServices, .discoveringCharacteristics, .subscribing, .open, .unusable] {
            #expect(phase.isConnected)
            #expect(!phase.isConnecting)
        }
    }

    @Test func restoredPhaseMapsPeripheralState() {
        #expect(Machine.restoredPhase(for: .connected) == .restoredConnected)
        #expect(Machine.restoredPhase(for: .connecting) == .connecting)
        #expect(Machine.restoredPhase(for: .disconnected) == nil)
        #expect(Machine.restoredPhase(for: .disconnecting) == nil)
    }

    @Test func shouldRediscoverServiceMatchesBitchatRule() {
        let ours = BLEIdentifiers.serviceUUID
        let other = CBUUID(string: "180D")
        #expect(Machine.shouldRediscoverService(invalidatedServiceUUIDs: [ours], cachedServiceUUIDs: [ours]))
        #expect(Machine.shouldRediscoverService(invalidatedServiceUUIDs: [other], cachedServiceUUIDs: nil))
        #expect(Machine.shouldRediscoverService(invalidatedServiceUUIDs: [other], cachedServiceUUIDs: [other]))
        #expect(!Machine.shouldRediscoverService(invalidatedServiceUUIDs: [other], cachedServiceUUIDs: [ours, other]))
    }
}

struct BLECentralLinkIDTests {
    @Test func linkIDIsPrefixedPeripheralIdentifier() {
        let peripheralID = "6F1A2B3C-0000-4000-8000-00000000ABCD"
        let link = BLECentralLinkIDs.linkID(forPeripheralID: peripheralID)
        #expect(link.rawValue == "c:6F1A2B3C-0000-4000-8000-00000000ABCD")
        #expect(BLECentralLinkIDs.peripheralID(for: link) == peripheralID)
    }

    @Test func otherLinkIDsAreNotCentralLinks() {
        #expect(BLECentralLinkIDs.peripheralID(for: LinkID(rawValue: "p:6F1A2B3C")) == nil)
        #expect(BLECentralLinkIDs.peripheralID(for: LinkID(rawValue: "c:")) == nil)
        #expect(BLECentralLinkIDs.peripheralID(for: LinkID(rawValue: "6F1A2B3C")) == nil)
    }
}

struct BLECentralAvailabilityMappingTests {
    @Test func managerStatesMapToAvailability() {
        let map = { BLECentralAvailabilityMapping.availability(state: $0, authorization: .allowedAlways) }
        #expect(map(.poweredOn) == .ready)
        #expect(map(.poweredOff) == .poweredOff)
        #expect(map(.unauthorized) == .unauthorized)
        #expect(map(.unsupported) == .unsupported)
        #expect(map(.resetting) == .unknown)
        #expect(map(.unknown) == .unknown)
    }

    @Test func deniedOrRestrictedAuthorizationWinsOverState() {
        for authorization: CBManagerAuthorization in [.denied, .restricted] {
            #expect(BLECentralAvailabilityMapping.availability(state: .unknown, authorization: authorization) == .unauthorized)
            #expect(BLECentralAvailabilityMapping.availability(state: .poweredOn, authorization: authorization) == .unauthorized)
        }
    }

    @Test func undeterminedAuthorizationFollowsState() {
        #expect(BLECentralAvailabilityMapping.availability(state: .unknown, authorization: .notDetermined) == .unknown)
        #expect(BLECentralAvailabilityMapping.availability(state: .poweredOn, authorization: .notDetermined) == .ready)
    }
}
