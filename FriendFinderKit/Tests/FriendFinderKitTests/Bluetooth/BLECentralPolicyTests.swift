import Foundation
import Testing
@testable import FriendFinderKit

struct BLECentralScanOptionTests {
    @Test func allowsDuplicatesOnlyWhenActiveNotLowPowerAndBelowBudget() {
        #expect(BLERadioController.scanAllowsDuplicates(appIsActive: true, lowPowerMode: false, connectedOrConnectingCount: 0))
        #expect(BLERadioController.scanAllowsDuplicates(appIsActive: true, lowPowerMode: false, connectedOrConnectingCount: 5))
        #expect(!BLERadioController.scanAllowsDuplicates(appIsActive: false, lowPowerMode: false, connectedOrConnectingCount: 0))
        #expect(!BLERadioController.scanAllowsDuplicates(appIsActive: true, lowPowerMode: true, connectedOrConnectingCount: 0))
        #expect(!BLERadioController.scanAllowsDuplicates(appIsActive: true, lowPowerMode: false, connectedOrConnectingCount: 6))
        #expect(!BLERadioController.scanAllowsDuplicates(appIsActive: true, lowPowerMode: false, connectedOrConnectingCount: 2, maxCentralLinks: 2))
    }
}

struct BLECentralConnectTimeoutTests {
    @Test func foregroundTimeoutCancelsAStillConnectingAttempt() {
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: true, isConnecting: true, isConnected: false, peripheralIsConnected: false, appIsActive: true
        ) == .cancel)
    }

    @Test func backgroundTimeoutLeavesTheConnectPending() {
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: true, isConnecting: true, isConnected: false, peripheralIsConnected: false, appIsActive: false
        ) == .deferWhileBackgrounded)
    }

    @Test func finishedAttemptsAreLeftAlone() {
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: true, isConnecting: false, isConnected: true, peripheralIsConnected: true, appIsActive: true
        ) == .none)
        // Torn down or failed: no state left.
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: true, isConnecting: false, isConnected: false, peripheralIsConnected: false, appIsActive: true
        ) == .none)
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: true, isConnecting: true, isConnected: false, peripheralIsConnected: true, appIsActive: true
        ) == .alreadyConnected)
    }

    @Test func aTimerFromAnEarlierAttemptLeavesTheCurrentAttemptAlone() {
        // Attempt 1 failed and attempt 2 began before attempt 1's timer fired.
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: false, isConnecting: true, isConnected: false, peripheralIsConnected: false, appIsActive: true
        ) == .none)
        #expect(BLERadioController.connectTimeoutDecision(
            isSameAttempt: false, isConnecting: true, isConnected: false, peripheralIsConnected: true, appIsActive: false
        ) == .none)
    }

    @Test func keepsBitchatForegroundTimeoutAndLinkLimit() {
        #expect(BLEConfig.bleConnectTimeoutSeconds == 8)
        #expect(BLEConfig.bleMaxCentralLinks == 6)
    }
}

struct BLECentralBackgroundConnectTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func budgetKeepsReservedSlotsAndNeverGoesNegative() {
        #expect(BLERadioController.backgroundConnectBudget(slotReserve: 2, connectedOrConnectingCount: 0) == 4)
        #expect(BLERadioController.backgroundConnectBudget(slotReserve: 2, connectedOrConnectingCount: 3) == 1)
        #expect(BLERadioController.backgroundConnectBudget(slotReserve: 2, connectedOrConnectingCount: 6) == 0)
        // Disconnect re-arm path: reserve 0 uses the freed slot even in a dense mesh.
        #expect(BLERadioController.backgroundConnectBudget(slotReserve: 0, connectedOrConnectingCount: 5) == 1)
    }

    @Test func pendingConnectWithoutAttemptClockIsAlwaysStale() {
        #expect(BLERadioController.isStalePendingConnect(lastConnectionAttempt: nil, now: now))
    }

    @Test func pendingConnectIsStaleOnlyAfterTheConnectTimeout() {
        #expect(!BLERadioController.isStalePendingConnect(lastConnectionAttempt: now.addingTimeInterval(-7.9), now: now))
        #expect(!BLERadioController.isStalePendingConnect(lastConnectionAttempt: now.addingTimeInterval(-8), now: now))
        #expect(BLERadioController.isStalePendingConnect(lastConnectionAttempt: now.addingTimeInterval(-8.1), now: now))
    }
}

struct BLECentralMaintenancePolicyTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func cadenceStretchesOnlyWhenIdle() {
        #expect(BLECentralMaintenancePolicy.interval(isIdle: false, lowPowerMode: false) == 5)
        #expect(BLECentralMaintenancePolicy.interval(isIdle: false, lowPowerMode: true) == 5)
        #expect(BLECentralMaintenancePolicy.interval(isIdle: true, lowPowerMode: false) == 15)
        #expect(BLECentralMaintenancePolicy.interval(isIdle: true, lowPowerMode: true) == 20)
    }

    @Test func idleRequiresNoLinksCandidatesOrPendingWrites() {
        #expect(BLECentralMaintenancePolicy.isIdle(hasActiveLinks: false, candidateCount: 0, hasPendingWrites: false))
        #expect(!BLECentralMaintenancePolicy.isIdle(hasActiveLinks: true, candidateCount: 0, hasPendingWrites: false))
        #expect(!BLECentralMaintenancePolicy.isIdle(hasActiveLinks: false, candidateCount: 1, hasPendingWrites: false))
        #expect(!BLECentralMaintenancePolicy.isIdle(hasActiveLinks: false, candidateCount: 0, hasPendingWrites: true))
    }

    @Test func cleanupEveryThirdCycleAndCounterResetsAtSix() {
        let cleanups = (1...6).filter(BLECentralMaintenancePolicy.shouldRunCleanup(cycle:))
        #expect(cleanups == [3, 6])
        #expect(!BLECentralMaintenancePolicy.shouldResetCounter(cycle: 5))
        #expect(BLECentralMaintenancePolicy.shouldResetCounter(cycle: 6))
    }

    @Test func backgroundWakeRunsCatchUpMaintenanceOnlyWhenStale() {
        #expect(BLECentralMaintenancePolicy.shouldRunBackgroundWakeMaintenance(
            appIsActive: false, lastMaintenanceAt: now.addingTimeInterval(-5), now: now
        ))
        #expect(!BLECentralMaintenancePolicy.shouldRunBackgroundWakeMaintenance(
            appIsActive: false, lastMaintenanceAt: now.addingTimeInterval(-4.9), now: now
        ))
        #expect(!BLECentralMaintenancePolicy.shouldRunBackgroundWakeMaintenance(
            appIsActive: true, lastMaintenanceAt: .distantPast, now: now
        ))
    }
}
