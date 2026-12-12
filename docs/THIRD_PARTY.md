# Cod preluat

Fiecare bucată de cod care nu a fost scrisă pentru acest proiect: de unde vine, sub ce licență, unde a ajuns și ce s-a schimbat.

Nimic nu provine din `bitchat-android` (GPLv3).

## Bitchat iOS

- Sursă: <https://github.com/permissionlesstech/bitchat>
- Commit: `669d5ea1fa0ca559850b9450a91368a99fb406e9` (11 dec 2026)
- Licență: Unlicense (domeniu public), verificată în fișierul `LICENSE` la clonare, pe 12 dec 2026

| Fișier în Bitchat | Fișier aici | Schimbări |
| --- | --- | --- |
| `bitchat/Services/BLE/BLEConnectionScheduler.swift` | `Bluetooth/BLEConnectionScheduler.swift` | Constantele vin din `BLEConfig` |
| `bitchat/Services/BLE/BLEOutboundWriteBuffer.swift` | `Bluetooth/BLEOutboundWriteBuffer.swift` | Scoasă prioritatea de transfer de fișiere |
| `bitchat/Services/BLE/BLEOutboundNotificationBuffer.swift` | `Bluetooth/BLEOutboundNotificationBuffer.swift` | Neschimbat |
| `bitchat/Services/BLE/BLELogRateLimiter.swift` | `Bluetooth/BLELogRateLimiter.swift` | `BoundedCache` înlocuit cu un dicționar limitat la 256 de chei |
| `bitchat/Services/BLE/BLEEngineScheduler.swift` | `Bluetooth/BLEEngineScheduler.swift` | Neschimbat |
| `bitchat/Services/TransportConfig.swift` (constante) | `Bluetooth/BLEConfig.swift` | Doar constantele folosite; patru valori relaxate pentru demo, cu originalul în comentariu |
| Testele pieselor BLE de mai sus, din `bitchatTests/` | `Tests/FriendFinderKitTests/Bluetooth/`, `Support/BLEEngineManualScheduler.swift` | Două așteptări adaptate la valorile relaxate |
| `bitchat/Services/RelayController.swift` | `Mesh/RelayController.swift` | Logica neschimbată; constantele vin din `MeshConfig` |
| `bitchat/Utils/BoundedCache.swift` | `Mesh/BoundedCache.swift` | Scoase metodele nefolosite |
| `bitchat/Utils/MessageDeduplicator.swift` | `Mesh/MessageDeduplicator.swift` | Ceas injectat; cheie compactă |
| `bitchat/Services/BLE/BLEScheduledRelayStore.swift` | `Mesh/ScheduledRelayStore.swift` | Generic după cheie; lucrează cu planificatorul injectat |
| `bitchat/Services/BLE/BLEIngressLinkRegistry.swift` | `Mesh/IngressLinkRegistry.swift` | Păstrate evidența legăturilor și cheia de deduplicare; scoase verificările de identitate și semnătură |
| `localPackages/BitFoundation/.../BinaryProtocol.swift` | `Mesh/MeshFrame.swift` | Doar antetul v1; fără semnătură, destinatar, rută, compresie, completare |
| `bitchat/Services/BLE/BLEService+LinkLayerCentralRole.swift`, `BLEService.swift` (crearea managerilor), `BLEService+LinkEventsAndReception.swift` (scriere, fundal), `BLEService+Maintenance.swift` | `Bluetooth/BLECentralRole.swift`, `BLECentralRole+Delegate.swift`, `BLECentralLinkMachine.swift` | Aceeași ordine a apelurilor CoreBluetooth; lanțul descoperire–abonare ca mașină de stări; fără „announce”, identități, Noise |
| `bitchat/Services/BLE/BLERadioController.swift` | `Bluetooth/BLERadioController.swift` | Scoase reclama, pauzele de fragmentare, modul de panică; temporizatoare injectate |
| `bitchat/Services/BLE/BLELinkStateStore.swift` | `Bluetooth/BLECentralLinkStateStore.swift` | Doar partea de central; fără `PeerID` |
| `bitchat/Services/NotificationStreamAssembler.swift` | `Bluetooth/NotificationStreamAssembler.swift` | Încadrare pe antetul nostru, limită de 180 de octeți, fără completare |
| `bitchat/Services/BLE/BLEService+LinkLayerPeripheralRole.swift`, `BLEService+OutboundTransport.swift` (notificări) | `Bluetooth/BLEPeripheralRole.swift` | UUID-uri proprii; legături în loc de „announce” |
| `bitchat/Services/BLE/BLEInboundWriteBuffer.swift` | `Bluetooth/BLEInboundWriteBuffer.swift` | Încadrare pe antetul nostru; limită de 512 octeți |
| `bitchat/Views/VerificationViews.swift` (generare și scanare QR) | `FriendFinderDemo/Sources/Components/QRCodeView.swift`, `QRScannerView.swift` | Reduse la generatorul CoreImage și la `AVCaptureMetadataOutput` |
| Testele pieselor de mai sus, din `bitchatTests/` | `Tests/FriendFinderKitTests/Mesh/`, `Bluetooth/` | Portate pe încadrarea și constantele noastre |

Căile din coloana a doua sunt relative la `FriendFinderKit/Sources/FriendFinderKit/`, dacă nu încep cu `Tests/`.

## libsecp256k1

- Sursă: bitcoin-core/secp256k1 v0.7.1, preluată din copia vendorizată a Bitchat (`localPackages/BitSecp256k1/Sources/CLibSecp256k1/`), commit `669d5ea`
- Licență: **MIT** (Pieter Wuille și colaboratorii); fișierul `COPYING` e păstrat lângă surse
- Unde: `FriendFinderKit/Sources/CLibSecp256k1/`, neschimbat. Folosit doar de biblioteca `FriendFinderNostr`; ținta `FriendFinderKit` nu depinde de el
- Verificare: `scripts/verify-secp256k1.sh` compară cele 67 de fișiere cu sumele din `scripts/secp256k1.sha256`

## Bitchat iOS, partea Nostr (biblioteca `FriendFinderNostr`)

Aceeași sursă și licență ca mai sus (Unlicense). Căile din coloana a doua sunt relative la `FriendFinderKit/Sources/FriendFinderNostr/`.

| Fișier în Bitchat | Fișier aici | Schimbări |
| --- | --- | --- |
| `localPackages/BitSecp256k1/Sources/BitSecp256k1/BitSecp256k1.swift` | `Secp256k1/BitSecp256k1.swift` | Din `public` în intern |
| `bitchat/Nostr/NostrEvent.swift` | `Nostr/NostrEvent.swift` | `kind` e un întreg; scos ajutorul NIP-17 |
| `bitchat/Nostr/NostrWireTypes.swift` | `Nostr/NostrWireTypes.swift` | Filtrele de chat înlocuite cu unul pe eticheta de grup |
| `bitchat/Nostr/NostrRelayConnection.swift` (rândurile 7–96) | `Nostr/NostrRelayConnection.swift` | Fără Tor |
| `bitchat/Nostr/NostrRelayBackoffPolicy.swift` | `Nostr/NostrRelayBackoffPolicy.swift` | Scoase variantele Tor |
| `bitchat/Nostr/NostrRelayInboundRouter.swift` (parsarea cadrelor) | `Nostr/NostrInboundMessage.swift` | Adăugate NOTICE, CLOSED, AUTH și limita de 2 KiB |
| `bitchat/Services/TransportConfig.swift` (constante Nostr) | `Relay/NostrRelayConfig.swift` | Doar constantele folosite |
| `bitchat/Nostr/NostrRelayManager.swift` (rândurile 58–65) | `NostrTransportConfiguration.swift` | Doar lista de relee implicite |
| `localPackages/BitSecp256k1/Tests/` | `Tests/FriendFinderNostrTests/BitSecp256k1Tests.swift` | Portate pe Swift Testing |

Managerul de relee, Tor, mesajele directe și canalele pe geohash din Bitchat nu au fost preluate.

## OpenStreetMap (conturul clădirii HALO Events Center)

- Sursă: OpenStreetMap, way 202691012, © OpenStreetMap contributors
- Licență: Open Database License (ODbL) 1.0, <https://www.openstreetmap.org/copyright>
- Unde: `FriendFinderDemo/Sources/Venue/Resources/halo-events.json`, câmpurile `outline` și `outlineSource`; coordonatele sunt copiate ca atare, fără alte date OSM
- Schimbări: conturul e păstrat întreg (9 puncte); amplasarea sălilor (`zones`) nu vine din OSM, e o estimare marcată `estimated`
- Atribuire în aplicație: „© OpenStreetMap” în ecranul „Vedere 3D” și, cu textul complet, în ecranul de diagnosticare; nu pe harta principală
