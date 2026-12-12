// Adapted from Bitchat (Unlicense): bitchatTests/Services/BLEScanDutyPolicyTests.swift @ 669d5ea
//
// The fragment scan pause tracker tests are gone with the tracker (no fragmentation).
import Testing
@testable import FriendFinderKit

struct BLEScanDutyPolicyTests {
    @Test
    func continuousScanWhenInactiveOrTrafficIsRecent() {
        #expect(BLEScanDutyPolicy.plan(
            appIsActive: false,
            connectedCount: 4,
            hasRecentTraffic: false
        ) == .continuous)

        #expect(BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: 4,
            hasRecentTraffic: true
        ) == .continuous)
    }

    @Test
    func continuousScanWhenActiveAndSolo() {
        let plan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: 0,
            hasRecentTraffic: false
        )
        #expect(plan == .continuous)
    }

    @Test
    func dutyCyclesWhenActiveAndIdleWithConnectedPeers() {
        for count in [1, 2, 3] {
            let plan = BLEScanDutyPolicy.plan(
                appIsActive: true,
                connectedCount: count,
                hasRecentTraffic: false
            )
            #expect(plan == .dutyCycle(
                onDuration: BLEConfig.bleDutyOnDuration,
                offDuration: BLEConfig.bleDutyOffDuration
            ))
        }
    }

    @Test
    func dutyCyclesDenseActiveMeshesWithDenseDurations() {
        let plan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: BLEConfig.bleHighDegreeThreshold,
            hasRecentTraffic: false
        )

        #expect(plan == .dutyCycle(
            onDuration: BLEConfig.bleDutyOnDurationDense,
            offDuration: BLEConfig.bleDutyOffDurationDense
        ))
    }

    @Test
    func lowPowerModeScansContinuouslyWithNoOpenLink() {
        // Bitchat duty-cycled 3 s on / 15 s off here: an isolated phone could
        // miss a newcomer for 15 s.
        let isolatedPlan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: 0,
            hasRecentTraffic: false,
            lowPowerMode: true
        )
        #expect(isolatedPlan == .continuous)
    }

    @Test
    func lowPowerModeDutyCyclesOnceALinkIsOpen() {
        let sparsePlan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: 1,
            hasRecentTraffic: false,
            lowPowerMode: true
        )
        #expect(sparsePlan == .dutyCycle(onDuration: 3.0, offDuration: 15.0))

        let densePlan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: BLEConfig.bleHighDegreeThreshold,
            hasRecentTraffic: false,
            lowPowerMode: true
        )
        #expect(densePlan == .dutyCycle(onDuration: 2.0, offDuration: 20.0))
        #expect(BLEConfig.bleDutyOnDurationLowPowerDense == 2.0 && BLEConfig.bleDutyOffDurationLowPowerDense == 20.0)

        // Active traffic still keeps continuous scanning so conversations stay snappy.
        let activePlan = BLEScanDutyPolicy.plan(
            appIsActive: true,
            connectedCount: 3,
            hasRecentTraffic: true,
            lowPowerMode: true
        )
        #expect(activePlan == .continuous)
    }
}
