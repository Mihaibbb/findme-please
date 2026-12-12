@preconcurrency import CoreBluetooth
import Foundation
import Testing
@testable import FriendFinderKit

/// The central role's decisions that need no live CoreBluetooth manager: what
/// a manager state does to the links, the open deadline, and the cap on
/// service-discovery retries.
struct BLECentralManagerStatePolicyTests {
    @Test
    func resettingRetiresEveryLinkAndForgetsTheInvalidatedHandles() {
        // Bitchat only logged `.resetting`: its links stayed "open" on dead
        // handles and the mesh kept sending on them.
        for running in [true, false] {
            for active in [true, false] {
                #expect(BLECentralManagerStatePolicy.actions(
                    for: .resetting, isRunning: running, isAppActive: active
                ) == [.retireAllLinks, .forgetRecentPeripherals])
            }
        }
    }

    @Test(arguments: [CBManagerState.poweredOff, .unauthorized, .unsupported, .unknown])
    func everyOtherStateBelowPoweredOnRetiresTheLinksButKeepsTheCache(state: CBManagerState) {
        #expect(BLECentralManagerStatePolicy.actions(
            for: state, isRunning: true, isAppActive: true
        ) == [.retireAllLinks])
    }

    @Test
    func poweredOnInTheForegroundRediscoversAndScans() {
        #expect(BLECentralManagerStatePolicy.actions(
            for: .poweredOn, isRunning: true, isAppActive: true
        ) == [.rediscoverRestoredLinks, .startScanning])
    }

    @Test
    func poweredOnWhileBackgroundedAlsoArmsBackgroundConnects() {
        // A background relaunch, or a power cycle while backgrounded: the
        // arming in appDidEnterBackground ran before poweredOn and did nothing.
        #expect(BLECentralManagerStatePolicy.actions(
            for: .poweredOn, isRunning: true, isAppActive: false
        ) == [.rediscoverRestoredLinks, .startScanning, .armBackgroundConnects])
    }

    @Test
    func poweredOnDoesNothingForAStoppedRole() {
        #expect(BLECentralManagerStatePolicy.actions(for: .poweredOn, isRunning: false, isAppActive: true).isEmpty)
        #expect(BLECentralManagerStatePolicy.actions(for: .poweredOn, isRunning: false, isAppActive: false).isEmpty)
    }
}

struct BLECentralOpenDeadlineTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test(arguments: [
        BLECentralLinkPhase.discoveringServices, .discoveringCharacteristics, .subscribing, .unusable, .restoredConnected
    ])
    func aConnectedPeripheralThatNeverOpensExpiresInTheForeground(phase: BLECentralLinkPhase) {
        #expect(!BLECentralLinkMachine.openDeadlineExpired(
            phase: phase, chainStartedAt: start, now: start.addingTimeInterval(9.9), appIsActive: true
        ))
        #expect(BLECentralLinkMachine.openDeadlineExpired(
            phase: phase, chainStartedAt: start, now: start.addingTimeInterval(10), appIsActive: true
        ))
    }

    @Test
    func openAndConnectingLinksNeverExpire() {
        let late = start.addingTimeInterval(3600)
        #expect(!BLECentralLinkMachine.openDeadlineExpired(phase: .open, chainStartedAt: start, now: late, appIsActive: true))
        // The connect timeout handles `.connecting`.
        #expect(!BLECentralLinkMachine.openDeadlineExpired(phase: .connecting, chainStartedAt: start, now: late, appIsActive: true))
    }

    @Test
    func noDeadlineWhileBackgroundedOrWithoutAStartTime() {
        let late = start.addingTimeInterval(3600)
        #expect(!BLECentralLinkMachine.openDeadlineExpired(
            phase: .subscribing, chainStartedAt: start, now: late, appIsActive: false
        ))
        // Restored before poweredOn, or already cancelled once.
        #expect(!BLECentralLinkMachine.openDeadlineExpired(
            phase: .subscribing, chainStartedAt: nil, now: late, appIsActive: true
        ))
    }

    @Test
    func theDeadlineIsTenSeconds() {
        #expect(BLEConfig.bleCentralOpenDeadlineSeconds == 10)
    }

    @Test
    func theChainStartsAgainOnConnectRestoreAndServiceChange() {
        #expect(BLECentralLinkMachine.entersChain(
            from: .connecting, to: BLECentralLinkMachine.next(from: .connecting, on: .didConnect).phase
        ))
        #expect(BLECentralLinkMachine.entersChain(
            from: .restoredConnected, to: BLECentralLinkMachine.next(from: .restoredConnected, on: .poweredOn).phase
        ))
        #expect(BLECentralLinkMachine.entersChain(
            from: .open, to: BLECentralLinkMachine.next(from: .open, on: .servicesModified(affectsOurService: true)).phase
        ))
        // Progress inside the chain does not restart the clock.
        #expect(!BLECentralLinkMachine.entersChain(from: .discoveringServices, to: .discoveringServices))
        #expect(!BLECentralLinkMachine.entersChain(from: .discoveringServices, to: .discoveringCharacteristics))
        #expect(!BLECentralLinkMachine.entersChain(from: .subscribing, to: .open))
    }
}

struct BLECentralServiceDiscoveryRetryTests {
    @Test
    func retriesAreCappedAtThree() {
        #expect(BLEConfig.bleCentralServiceDiscoveryMaxRetries == 3)
        #expect(BLECentralLinkMachine.allowsServiceDiscoveryRetry(retriesSoFar: 0))
        #expect(BLECentralLinkMachine.allowsServiceDiscoveryRetry(retriesSoFar: 2))
        #expect(!BLECentralLinkMachine.allowsServiceDiscoveryRetry(retriesSoFar: 3))
        #expect(!BLECentralLinkMachine.allowsServiceDiscoveryRetry(retriesSoFar: 10))
    }

    @Test
    func aFailedDiscoveryStillAsksForARetry() {
        // The cap is applied by the role; the machine keeps Bitchat's command.
        #expect(BLECentralLinkMachine.next(from: .discoveringServices, on: .servicesDiscovered(.failed)) == .init(
            phase: .discoveringServices,
            commands: [.retryDiscoverServices(after: BLEConfig.bleServiceDiscoveryRetryDelaySeconds)]
        ))
    }
}
