// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEIngressLinkRegistry.swift @ 669d5ea
//
// Kept: the per-frame record of which links and neighbours delivered a frame
// (`recordIfNew`, `allLinks`, `allPeerIDs`, `prune`) and the dedup key
// (`messageID`). Removed: the packet-context and ingress-guard logic, which
// depends on chat identities, signatures, sync replies and recipients.
// Keys are our `LinkID` and `SessionID` instead of Bitchat's link enum and `PeerID`.
// The dedup key is a fixed-size struct of the same four parts instead of
// Bitchat's formatted string, so the large dedup cache stays small in memory.
// `prune` also drops records stamped after `now` (the wall clock went back).

import CryptoKit
import Foundation

/// The dedup key (WIRE_FORMAT §6 rule 4): sender, sentAt, type and the first
/// 4 bytes of SHA-256(payload). TTL is not part of it. 21 bytes of fields,
/// stride 24, no heap storage.
struct MeshMessageID: Hashable, Sendable {
    let senderID: UInt64
    let sentAtMillis: UInt64
    /// The first 4 bytes of SHA-256(payload), big-endian.
    let payloadDigestPrefix: UInt32
    let type: UInt8
}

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

    private var ingressByMessageID: [MeshMessageID: IngressLinkRecord] = [:]
    private var additionalByMessageID: [MeshMessageID: AdditionalIngress] = [:]

    /// Number of frames with a live primary record.
    var count: Int {
        ingressByMessageID.count
    }

    mutating func removeAll() {
        ingressByMessageID.removeAll()
        additionalByMessageID.removeAll()
    }

    /// Every ingress link that has delivered this frame within its tracking
    /// window (primary arrival plus any secondary copies). Relays exclude all
    /// of them so a copy arriving during the jitter window is not echoed back.
    func allLinks(forMessageID messageID: MeshMessageID) -> Set<LinkID> {
        guard let primary = ingressByMessageID[messageID] else { return [] }
        var links = additionalByMessageID[messageID]?.links ?? []
        links.insert(primary.link)
        return links
    }

    /// Every neighbour that has delivered this frame within its tracking window.
    func allPeerIDs(forMessageID messageID: MeshMessageID) -> Set<SessionID> {
        guard let primary = ingressByMessageID[messageID] else { return [] }
        var peers = additionalByMessageID[messageID]?.peerIDs ?? []
        peers.insert(primary.peerID)
        return peers
    }

    @discardableResult
    mutating func recordIfNew(
        messageID: MeshMessageID,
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

    /// Keeps only records stamped in `cutoff...now`. A record stamped after `now`
    /// was made before the wall clock went back and would otherwise live on.
    mutating func prune(before cutoff: Date, now: Date) {
        ingressByMessageID = ingressByMessageID.filter { $0.value.timestamp >= cutoff && $0.value.timestamp <= now }
        if !additionalByMessageID.isEmpty {
            additionalByMessageID = additionalByMessageID.filter { ingressByMessageID[$0.key] != nil }
        }
    }

    /// Marks the content keys of announcement frames: not a frame type on the wire.
    static let announcementContentType: UInt8 = 0xB0
    /// Marks the content keys of drop frames (WIRE_FORMAT §14).
    static let dropContentType: UInt8 = 0xB1
    /// Marks the content keys of DJ pass frames (WIRE_FORMAT §14).
    static let dropPassContentType: UInt8 = 0xB2

    /// For an announcement frame, a second dedup key that depends on the payload only
    /// (the signed part), whoever sent it and whenever: the first 12 bytes of
    /// SHA-256(payload) in `sentAtMillis` and `payloadDigestPrefix`, sender 0 and the type
    /// `announcementContentType`. A forged variant of a real part hashes differently, so it
    /// cannot shadow the real one. Drop Sync frames (`drop`, `dropPass`) are signed the same
    /// way and get a content key too, with the types `dropContentType` and
    /// `dropPassContentType`. nil for every other frame type.
    static func announcementContentID(for frame: MeshFrame) -> MeshMessageID? {
        let contentType: UInt8
        switch frame.header.type {
        case .announcement: contentType = announcementContentType
        case .drop: contentType = dropContentType
        case .dropPass: contentType = dropPassContentType
        default: return nil
        }
        let digest = Array(SHA256.hash(data: frame.payload))
        var high: UInt64 = 0
        for byte in digest[0..<8] { high = high << 8 | UInt64(byte) }
        var low: UInt32 = 0
        for byte in digest[8..<12] { low = low << 8 | UInt32(byte) }
        return MeshMessageID(senderID: 0, sentAtMillis: high, payloadDigestPrefix: low, type: contentType)
    }

    /// The dedup key for `frame` (see `MeshMessageID`).
    static func messageID(for frame: MeshFrame) -> MeshMessageID {
        var prefix: UInt32 = 0
        for byte in SHA256.hash(data: frame.payload).prefix(4) {
            prefix = prefix << 8 | UInt32(byte)
        }
        return MeshMessageID(
            senderID: frame.header.senderID.rawValue,
            sentAtMillis: frame.header.sentAtMillis,
            payloadDigestPrefix: prefix,
            type: frame.header.type.rawValue
        )
    }
}
