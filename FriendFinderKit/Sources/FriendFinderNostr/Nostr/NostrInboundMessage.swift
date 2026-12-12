// Adapted from Bitchat (Unlicense): bitchat/Nostr/NostrRelayInboundRouter.swift @ 669d5ea (`ParsedInbound`, lines 437–495)
// Changes: renamed; adds NOTICE, CLOSED and AUTH; an EVENT frame over
// NostrRelayConfig.maxInboundEventFrameBytes is reported as `.oversizedEvent`
// instead of parsed; the general frame bound comes from NostrRelayConfig.

import Foundation

enum NostrInboundMessage {
    case event(subId: String, event: NostrEvent)
    case oversizedEvent
    case ok(eventId: String, success: Bool, reason: String)
    case eose(subscriptionId: String)
    case closed(subscriptionId: String, reason: String)
    case notice(String)
    case auth

    init?(_ message: URLSessionWebSocketTask.Message) {
        guard let data = message.dataWithinInboundLimit,
              let array = try? JSONSerialization.jsonObject(with: data) as? [Any],
              array.count >= 2,
              let type = array[0] as? String else {
            return nil
        }

        switch type {
        case "EVENT":
            guard data.count <= NostrRelayConfig.maxInboundEventFrameBytes else {
                self = .oversizedEvent
                return
            }
            if array.count >= 3,
               let subId = array[1] as? String,
               let eventDict = array[2] as? [String: Any],
               let event = try? NostrEvent(from: eventDict) {
                self = .event(subId: subId, event: event)
                return
            }
            return nil
        case "EOSE":
            if let subId = array[1] as? String {
                self = .eose(subscriptionId: subId)
                return
            }
            return nil
        case "OK":
            if array.count >= 3,
               let eventId = array[1] as? String,
               let success = array[2] as? Bool {
                let reason = array.count >= 4 ? (array[3] as? String ?? "no reason given") : "no reason given"
                self = .ok(eventId: eventId, success: success, reason: reason)
                return
            }
            return nil
        case "CLOSED":
            if let subId = array[1] as? String {
                let reason = array.count >= 3 ? (array[2] as? String ?? "") : ""
                self = .closed(subscriptionId: subId, reason: reason)
                return
            }
            return nil
        case "NOTICE":
            if let text = array[1] as? String {
                self = .notice(text)
                return
            }
            return nil
        case "AUTH":
            self = .auth
            return
        default:
            return nil
        }
    }
}

private extension URLSessionWebSocketTask.Message {
    /// Prefer rejecting oversized frames before UTF-8/Data materialization
    /// where we can (string length), and always before JSON parse.
    var dataWithinInboundLimit: Data? {
        let maxBytes = NostrRelayConfig.maxInboundFrameBytes
        switch self {
        case .string(let text):
            guard text.utf8.count <= maxBytes else { return nil }
            return text.data(using: .utf8)
        case .data(let data):
            guard data.count <= maxBytes else { return nil }
            return data
        @unknown default:
            return nil
        }
    }
}

extension String {
    /// NIP-01 machine-readable prefix for a relay that requires NIP-42 authentication.
    var isAuthRequiredReason: Bool { hasPrefix("auth-required:") }
}
