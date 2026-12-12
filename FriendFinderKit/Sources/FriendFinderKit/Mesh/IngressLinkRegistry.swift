// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEIngressLinkRegistry.swift @ 669d5ea
//
// Kept: the per-frame record of which links and neighbours delivered a frame
// (`recordIfNew`, `allLinks`, `allPeerIDs`, `prune`) and the dedup key
// (`messageID`). Removed: the packet-context and ingress-guard logic, which
// depends on chat identities, signatures, sync replies and recipients.
// Keys are our `LinkID` and `SessionID` instead of Bitchat's link enum and `PeerID`.

import CryptoKit
import Foundation

struct IngressLinkRecord: Equatable {
    let link: LinkID
    let peerID: SessionID
    let timestamp: Date
}

struct IngressLinkRegistry {
    private struct AdditionalIngress {
        var links: Set<LinkID> = []
        var peerIDs: Set<SessionID> = []
    }

    private var ingressByMessageID: [String: IngressLinkRecord] = [:]
    private var additionalByMessageID: [String: AdditionalIngress] = [:]

    var isEmpty: Bool {
        ingressByMessageID.isEmpty
    }

    mutating func removeAll() {
        ingressByMessageID.removeAll()
        additionalByMessageID.removeAll()
    }

    func record(forMessageID messageID: String) -> IngressLinkRecord? {
        ingressByMessageID[messageID]
    }

    /// Every ingress link that has delivered this frame within its tracking
    /// window (primary arrival plus any secondary copies). Relays exclude all
    /// of them so a copy arriving during the jitter window is not echoed back.
    func allLinks(forMessageID messageID: String) -> Set<LinkID> {
        guard let primary = ingressByMessageID[messageID] else { return [] }
        var links = additionalByMessageID[messageID]?.links ?? []
        links.insert(primary.link)
        return links
    }

    /// Every neighbour that has delivered this frame within its tracking window.
    func allPeerIDs(forMessageID messageID: String) -> Set<SessionID> {
        guard let primary = ingressByMessageID[messageID] else { return [] }
        var peers = additionalByMessageID[messageID]?.peerIDs ?? []
        peers.insert(primary.peerID)
        return peers
    }

    @discardableResult
    mutating func recordIfNew(
        messageID: String,
        link: LinkID,
        peerID: SessionID,
        now: Date,
        lifetime: TimeInterval
    ) -> Bool {
        if let existing = ingressByMessageID[messageID],
           now.timeIntervalSince(existing.timestamp) <= lifetime {
            var additional = additionalByMessageID[messageID] ?? AdditionalIngress()
            additional.links.insert(link)
            additional.peerIDs.insert(peerID)
            additionalByMessageID[messageID] = additional
            return false
        }

        ingressByMessageID[messageID] = IngressLinkRecord(link: link, peerID: peerID, timestamp: now)
        additionalByMessageID.removeValue(forKey: messageID)
        return true
    }

    mutating func prune(before cutoff: Date) {
        ingressByMessageID = ingressByMessageID.filter { $0.value.timestamp >= cutoff }
        if !additionalByMessageID.isEmpty {
            additionalByMessageID = additionalByMessageID.filter { ingressByMessageID[$0.key] != nil }
        }
    }

    /// The dedup key (WIRE_FORMAT §6 rule 4): sender, sentAt, type and the first
    /// 4 bytes of SHA-256(payload), formatted as Bitchat does. TTL is not part of it.
    static func messageID(for frame: MeshFrame) -> String {
        let digestPrefix = SHA256.hash(data: frame.payload)
            .prefix(4)
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(frame.header.senderID)-\(frame.header.sentAtMillis)-\(frame.header.type.rawValue)-\(digestPrefix)"
    }
}
