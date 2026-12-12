// Adapted from Bitchat (Unlicense): bitchat/Services/BLE/BLEService+LinkLayerCentralRole.swift @ 669d5ea
@preconcurrency import CoreBluetooth
import Foundation

// Pure pieces of the central role, kept free of live CoreBluetooth objects so
// they can be unit-tested: the per-peripheral connect → discover → subscribe
// state machine, the link-ID naming, and the manager-state → availability map.
// The CoreBluetooth call order they encode is Bitchat's
// (bitchat/Services/BLE/BLEService+LinkLayerCentralRole.swift @ 669d5ea).

// MARK: - Link phase

/// Where one peripheral is in the chain that ends in an open link.
enum BLECentralLinkPhase: Equatable, Sendable {
    /// `connect` issued (foreground attempt, pending background connect, or a
    /// pending connect rebuilt by state restoration).
    case connecting
    /// Connected in a previous process and handed back by state restoration.
    /// Service rediscovery waits for `poweredOn`: CoreBluetooth drops commands
    /// issued during restoration.
    case restoredConnected
    case discoveringServices
    case discoveringCharacteristics
    /// `setNotifyValue(true)` issued; waiting for the CCCD write to be confirmed.
    case subscribing
    /// Notify confirmed: frames can move both ways. Only this phase is a link.
    case open
    /// Connected, but notify was turned off or the characteristic cannot notify.
    /// Nothing re-subscribes (as in Bitchat); the slot frees on disconnect.
    case unusable

    var isConnecting: Bool { self == .connecting }
    var isConnected: Bool { self != .connecting }
    var isOpen: Bool { self == .open }

    /// Connected but without a usable characteristic yet: what Bitchat's
    /// `isConnected && characteristic == nil` rediscovery predicate selects.
    var awaitsCharacteristic: Bool {
        switch self {
        case .restoredConnected, .discoveringServices, .discoveringCharacteristics:
            return true
        case .connecting, .subscribing, .open, .unusable:
            return false
        }
    }
}

enum BLECentralServiceDiscovery: Equatable, Sendable {
    case failed
    /// The callback carried no services array.
    case noServices
    /// Services came back without ours: not one of our phones.
    case serviceMissing
    case found
}

enum BLECentralCharacteristicDiscovery: Equatable, Sendable {
    case failed
    case characteristicMissing
    case found(supportsNotify: Bool)
}

enum BLECentralLinkInput: Equatable, Sendable {
    case didConnect
    /// `poweredOn` arrived; restored or stalled connected links rediscover.
    case poweredOn
    case servicesDiscovered(BLECentralServiceDiscovery)
    case characteristicsDiscovered(BLECentralCharacteristicDiscovery)
    case notificationStateUpdated(isNotifying: Bool, failed: Bool)
    /// `didModifyServices`; `affectsOurService` is Bitchat's
    /// `shouldRediscoverBitChatService` answer.
    case servicesModified(affectsOurService: Bool)
}

/// What the role must do with CoreBluetooth or the layer above, in order.
enum BLECentralLinkCommand: Equatable, Sendable {
    case discoverServices
    /// Retry after a failed service discovery if the peripheral is still connected.
    case retryDiscoverServices(after: TimeInterval)
    case discoverCharacteristics
    /// Keep the discovered characteristic for writes.
    case storeCharacteristic
    case subscribe
    /// Drop the characteristic and the half-assembled notification stream.
    case forgetCharacteristic
    case cancelConnection
    case emitOpened
    case emitClosed
}

struct BLECentralLinkTransition: Equatable, Sendable {
    var phase: BLECentralLinkPhase
    var commands: [BLECentralLinkCommand]
}

enum BLECentralLinkMachine {
    static func next(
        from phase: BLECentralLinkPhase,
        on input: BLECentralLinkInput
    ) -> BLECentralLinkTransition {
        switch input {
        case .didConnect:
            // A connect cannot complete on an open link; close it defensively
            // so `.opened`/`.closed` stay paired.
            let close: [BLECentralLinkCommand] = phase.isOpen ? [.emitClosed] : []
            return .init(phase: .discoveringServices, commands: close + [.discoverServices])

        case .poweredOn:
            guard phase.awaitsCharacteristic else { return .init(phase: phase, commands: []) }
            return .init(phase: .discoveringServices, commands: [.discoverServices])

        case .servicesDiscovered(let result):
            switch result {
            case .failed:
                return .init(
                    phase: phase,
                    commands: [.retryDiscoverServices(after: BLEConfig.bleServiceDiscoveryRetryDelaySeconds)]
                )
            case .noServices:
                return .init(phase: phase, commands: [])
            case .serviceMissing:
                // Not one of our phones - disconnect.
                return .init(phase: phase, commands: [.cancelConnection])
            case .found:
                return .init(phase: .discoveringCharacteristics, commands: [.discoverCharacteristics])
            }

        case .characteristicsDiscovered(let result):
            switch result {
            case .failed, .characteristicMissing:
                // Bitchat logs and waits; the link holds its slot until disconnect.
                return .init(phase: phase, commands: [])
            case .found(let supportsNotify):
                guard supportsNotify else {
                    return .init(phase: .unusable, commands: [.storeCharacteristic])
                }
                return .init(phase: .subscribing, commands: [.storeCharacteristic, .subscribe])
            }

        case .notificationStateUpdated(let isNotifying, let failed):
            if failed {
                return .init(phase: phase, commands: [])
            }
            if isNotifying {
                guard !phase.isOpen else { return .init(phase: .open, commands: []) }
                guard phase == .subscribing else { return .init(phase: phase, commands: []) }
                return .init(phase: .open, commands: [.emitOpened])
            }
            guard phase.isOpen || phase == .subscribing else { return .init(phase: phase, commands: []) }
            return .init(phase: .unusable, commands: phase.isOpen ? [.emitClosed] : [])

        case .servicesModified(let affectsOurService):
            guard affectsOurService, phase.isConnected else { return .init(phase: phase, commands: []) }
            let close: [BLECentralLinkCommand] = phase.isOpen ? [.emitClosed] : []
            return .init(
                phase: .discoveringServices,
                commands: close + [.forgetCharacteristic, .discoverServices]
            )
        }
    }

    /// Notifications are delivered upward only on an open link.
    static func deliversNotifications(in phase: BLECentralLinkPhase) -> Bool {
        phase.isOpen
    }

    /// Bitchat: `BLEService.shouldRediscoverBitChatService`.
    static func shouldRediscoverService(
        invalidatedServiceUUIDs: [CBUUID],
        cachedServiceUUIDs: [CBUUID]?,
        serviceUUID: CBUUID = BLEIdentifiers.serviceUUID
    ) -> Bool {
        invalidatedServiceUUIDs.contains(serviceUUID) || cachedServiceUUIDs?.contains(serviceUUID) != true
    }

    /// Restored peripherals: what phase a CoreBluetooth state maps to.
    static func restoredPhase(for state: CBPeripheralState) -> BLECentralLinkPhase? {
        switch state {
        case .connected: return .restoredConnected
        case .connecting: return .connecting
        case .disconnected, .disconnecting: return nil
        @unknown default: return nil
        }
    }
}

// MARK: - Link IDs

enum BLECentralLinkIDs {
    static let prefix = "c:"

    static func linkID(forPeripheralID peripheralID: String) -> LinkID {
        LinkID(rawValue: prefix + peripheralID)
    }

    /// The peripheral identifier for a central link ID, or nil for any other link.
    static func peripheralID(for link: LinkID) -> String? {
        guard link.rawValue.hasPrefix(prefix) else { return nil }
        let id = String(link.rawValue.dropFirst(prefix.count))
        return id.isEmpty ? nil : id
    }
}

// MARK: - Availability

enum BLECentralAvailabilityMapping {
    static func availability(
        state: CBManagerState,
        authorization: CBManagerAuthorization
    ) -> LinkLayerAvailability {
        switch authorization {
        case .denied, .restricted:
            return .unauthorized
        case .notDetermined, .allowedAlways:
            break
        @unknown default:
            break
        }
        switch state {
        case .poweredOn: return .ready
        case .poweredOff: return .poweredOff
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        // Transient: another state update follows when the stack is back.
        case .resetting, .unknown: return .unknown
        @unknown default: return .unknown
        }
    }
}
