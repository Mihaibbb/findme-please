// Adapted from Bitchat (Unlicense): bitchatTests/Services/RelayControllerTests.swift @ 669d5ea
//
// All of Bitchat's cases still apply, since `RelayController` is unchanged;
// `TransportConfig` became `MeshConfig.standard`. The last three tests are new and
// pin down the broadcast path MeshRelay uses.

import Foundation
import Testing
@testable import FriendFinderKit

struct RelayControllerTests {
    private let config = MeshConfig.standard

    @Test
    func ttlOne_doesNotRelay() async {
        let decision = RelayController.decide(
            ttl: 1,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: 0,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(!decision.shouldRelay)
        #expect(decision.newTTL == 1)
    }

    @Test
    func handshake_alwaysRelaysWithTTLDecrement() async {
        let decision = RelayController.decide(
            ttl: 3,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: true,
            isAnnounce: false,
            degree: 3,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(decision.shouldRelay)
        #expect(decision.newTTL == 2)
        #expect(decision.delayMs >= 10 && decision.delayMs <= 35)
    }

    @Test
    func localRecipientDoesNotRelayDirectedTraffic() async {
        let decision = RelayController.decide(
            ttl: 7,
            senderIsSelf: false,
            recipientIsSelf: true,
            isEncrypted: true,
            isDirectedEncrypted: true,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: 3,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(!decision.shouldRelay)
        #expect(decision.newTTL == 7)
    }

    @Test
    func fragment_relaysWithFragmentCap() async {
        let decision = RelayController.decide(
            ttl: 10,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: true,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: 3,
            highDegreeThreshold: config.highDegreeThreshold
        )

        let ttlCap = min(UInt8(10), config.fragmentRelayTtlCap)
        let expected = ttlCap &- 1

        #expect(decision.shouldRelay)
        #expect(decision.newTTL == expected)
        #expect(decision.delayMs >= config.fragmentRelayMinDelayMs)
        #expect(decision.delayMs <= config.fragmentRelayMaxDelayMs)
    }

    @Test
    func sparseChain_relaysAtFullIncomingDepth() async {
        // Thin chains (degree <= 2) are exactly the topology that needs every
        // hop, so no clamp below the incoming TTL is applied.
        let decision = RelayController.decide(
            ttl: 7,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: 2,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(decision.shouldRelay)
        #expect(decision.newTTL == 6)
    }

    @Test
    func denseGraph_clampsFragmentTTLHarder() async {
        let decision = RelayController.decide(
            ttl: 10,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: true,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: config.highDegreeThreshold,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(decision.shouldRelay)
        #expect(decision.newTTL == config.fragmentRelayTtlCapDense - 1)
    }

    @Test
    func voiceFrame_relaysWithFragmentPolicy() async {
        let sparse = RelayController.decide(
            ttl: 7,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            isVoiceFrame: true,
            degree: 3,
            highDegreeThreshold: config.highDegreeThreshold
        )
        #expect(sparse.shouldRelay)
        #expect(sparse.newTTL == min(UInt8(7), config.fragmentRelayTtlCap) &- 1)
        #expect(sparse.delayMs >= config.fragmentRelayMinDelayMs)
        #expect(sparse.delayMs <= config.fragmentRelayMaxDelayMs)

        let dense = RelayController.decide(
            ttl: 7,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            isVoiceFrame: true,
            degree: config.highDegreeThreshold,
            highDegreeThreshold: config.highDegreeThreshold
        )
        #expect(dense.shouldRelay)
        #expect(dense.newTTL == config.fragmentRelayTtlCapDense - 1)
    }

    @Test
    func requestSync_neverRelaysEvenWithTTLHeadroom() async {
        let decision = RelayController.decide(
            ttl: 7,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            isRequestSync: true,
            degree: 3,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(!decision.shouldRelay)
    }

    @Test
    func denseGraph_capsTTL() async {
        let decision = RelayController.decide(
            ttl: 10,
            senderIsSelf: false,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: config.highDegreeThreshold,
            highDegreeThreshold: config.highDegreeThreshold
        )

        #expect(decision.shouldRelay)
        #expect(decision.newTTL == 4)
    }

    // MARK: - New: the plain-broadcast path MeshRelay uses

    private func broadcast(ttl: UInt8, degree: Int, senderIsSelf: Bool = false) -> RelayDecision {
        RelayController.decide(
            ttl: ttl,
            senderIsSelf: senderIsSelf,
            isEncrypted: false,
            isDirectedEncrypted: false,
            isFragment: false,
            isDirectedFragment: false,
            isHandshake: false,
            isAnnounce: false,
            degree: degree,
            highDegreeThreshold: config.highDegreeThreshold
        )
    }

    @Test
    func broadcastTTLByDegree() {
        // degree <= 2: full depth; 3...5: clamp to 6; >= 6: clamp to 5. newTTL = limit - 1.
        let expected: [(degree: Int, newTTL: UInt8)] = [(0, 6), (1, 6), (2, 6), (3, 5), (5, 5), (6, 4), (12, 4)]
        for (degree, newTTL) in expected {
            let decision = broadcast(ttl: 7, degree: degree)
            #expect(decision.shouldRelay)
            #expect(decision.newTTL == newTTL, "degree \(degree)")
        }
        // Incoming TTL above 7 is capped at 7 first.
        #expect(broadcast(ttl: 200, degree: 1).newTTL == 6)
        // The dense clamp never goes below 2, so TTL 2 still relays once.
        #expect(broadcast(ttl: 2, degree: 9).newTTL == 1)
    }

    @Test
    func broadcastJitterByDegree() {
        let bands: [(degrees: [Int], range: ClosedRange<Int>)] = [
            ([0, 1, 2], config.relayJitterDegree0to2Ms),
            ([3, 4, 5], config.relayJitterDegree3to5Ms),
            ([6, 9], config.relayJitterDegree6to9Ms),
            ([10, 40], config.relayJitterDegree10PlusMs),
        ]
        for band in bands {
            for degree in band.degrees {
                for _ in 0..<50 {
                    #expect(band.range.contains(broadcast(ttl: 7, degree: degree).delayMs))
                }
            }
        }
    }

    @Test
    func broadcastNeverRelaysOwnFramesOrTTLOneOrZero() {
        #expect(!broadcast(ttl: 7, degree: 1, senderIsSelf: true).shouldRelay)
        #expect(!broadcast(ttl: 1, degree: 1).shouldRelay)
        #expect(!broadcast(ttl: 0, degree: 1).shouldRelay)
        #expect(broadcast(ttl: 2, degree: 1).shouldRelay)
    }
}
