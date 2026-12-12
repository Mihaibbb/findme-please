// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEScheduledRelayStore.swift @ 669d5ea
//
// Changes: renamed; holds `MeshScheduledWork` instead of `DispatchWorkItem`.

import Foundation

struct ScheduledRelayStore {
    private var relays: [String: MeshScheduledWork] = [:]

    var count: Int {
        relays.count
    }

    var isEmpty: Bool {
        relays.isEmpty
    }

    mutating func schedule(_ workItem: MeshScheduledWork, messageID: String) {
        relays[messageID] = workItem
    }

    @discardableResult
    mutating func remove(messageID: String) -> MeshScheduledWork? {
        relays.removeValue(forKey: messageID)
    }

    @discardableResult
    mutating func cancel(messageID: String) -> Bool {
        guard let workItem = relays.removeValue(forKey: messageID) else {
            return false
        }

        workItem.cancel()
        return true
    }

    mutating func cancelAll() {
        relays.values.forEach { $0.cancel() }
        relays.removeAll()
    }

    mutating func removeAllIfOverCapacity(_ maxCount: Int) {
        if relays.count > maxCount {
            cancelAll()
        }
    }
}
