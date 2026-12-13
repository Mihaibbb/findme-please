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

## OpenStreetMap (conturul clădirii HALO Events Center, aleile și parcările din jur)

- Sursă: OpenStreetMap, way 202691012, © OpenStreetMap contributors
- Licență: Open Database License (ODbL) 1.0, <https://www.openstreetmap.org/copyright>
- Unde: `FriendFinderDemo/Sources/Venue/Resources/halo-events.json`, câmpurile `outline` și `outlineSource`; coordonatele sunt copiate ca atare
- Schimbări: conturul e păstrat întreg (9 puncte); amplasarea sălilor (`zones`) nu vine din OSM, e o estimare marcată `estimated`
- Interogare (13 dec 2026): API-ul Overpass, <https://overpass-api.de/api/interpreter>, `highway`, `building`, `amenity=parking`, `barrier`, `entrance`, `amenity` pe o rază de 450 m în jurul centrului (44,476485; 26,062552), cu identificare generică a clientului, fără date personale.
- Preluat în plus față de contur (cheile `paths`, `parking`, `roads`, `entrances`): căile de serviciu (`highway=service`, fără `parking_aisle` și `driveway`) pe 235 m, cu nodurile păstrate doar la intersecții și la abateri peste 4 m de linie (o bază de 40 de noduri OSM, id-ul fiecărui nod OSM e în `paths.nodes[].id` cu prefixul `n`); poligoanele parcărilor Parcare D1 (way 202691013, 250 de locuri), Parcare D2 (way 202691019, 250) și Parcare C (way 202691391, 500), cu numele și capacitatea din etichete; liniile străzii Bulevardul Expoziției (șase way-uri `highway=tertiary`); trei bariere: nod 2126502975 (Poarta C), nod 2126502965 (poarta de nord), nod 10865788761 (poarta Romexpo sud). Fiecare element are `source: osm`.
- Părțile din OSM sunt marcate `source: osm`; cele marcate `estimat` sunt ale proiectului. Atribuirea de mai jos acoperă ambele, fiindcă graful le amestecă.
- Atribuire în aplicație: „© OpenStreetMap” în ecranul „Vedere 3D” și, cu textul complet, în ecranul de diagnosticare; nu pe harta principală

## Surse publice despre HALO Events Center (fapte, nu cod)

Numai fapte, citate cu sursa, fără text sau imagini copiate; la prezentare se spune doar ce e confirmat aici.

- Universum, „Large Scale immersive events space”, <https://universum.ro/en/concepts/halo-events-center/> (vizitat 13 dec 2026): trei săli: Glow LED 360 (474 m², 7,3 m înălțime, 500 teatru, 800 cocktail, 290 mese rotunde), Aura Lounge (440 m², 7,3 m, 220 teatru, 650 cocktail, 120 mese) și Nexus Hall (1.165 m², 7,3 m, 1.000 teatru, 2.000 cocktail, 570 mese). Acces auto „Intrarea C” din Bulevardul Expoziției. Aceste cifre sunt cele din `zones`.
- HALO, <https://halo.ro> (13 dec 2026): adresa Bulevardul Expoziției, 011465 București; trei spații: Glow LED 360° („cel mai mare spațiu LED 360° din Europa”), AURA Lounge și Nexus Hall („spațiu negru, fără decor fix”).
- Presă: Revista Biz, <https://www.revistabiz.ro/investitie-de-peste-4-milioane-de-euro-in-deschiderea-halo-events-un-spatiu-de-evenimente-din-bucuresti/>; Forbes România, <https://www.forbes.ro/?p=477427>; Romania Insider, <https://www.romania-insider.com/halo-events-space-opens-bucharest-2025>; StartupCafe, <https://startupcafe.ro/?p=90892>: investiție de peste 4 milioane de euro, circa 2.371–2.400 m² în interior, capacitate maximă de 4.600 de persoane în interior (după presă), ecran panoramic de 465 m² și peste 38 de milioane de pixeli, terasă exterioară de 2.000 m² anunțată pentru anul următor. Unele articole numesc salonul „Orbix Lounge”; pagina operatorului și cea a Universum spun „Aura Lounge”, nume păstrat aici.
- Nu există în surse: planul interior, pozițiile sălilor una față de alta, fațada, intrarea pietonală principală, localizarea barurilor, toaletelor, a punctului medical și a food court-ului. Vezi `docs/VENUE_HALO.md`.

## Montserrat (fontul titlurilor)

- Sursă: <https://github.com/JulietaUla/Montserrat>, ramura `master`, fișierele `fonts/ttf/Montserrat-ExtraBold.ttf` și `fonts/ttf/Montserrat-Black.ttf`, descărcate pe 13 dec 2026
- Licență: SIL Open Font License 1.1; textul e în `FriendFinderDemo/Sources/Fonts/OFL.txt`, copiat din același depozit
- Unde: `FriendFinderDemo/Sources/Fonts/`, în aplicație prin grupul sincronizat cu sistemul de fișiere; înregistrate la prima folosire în `Components/Typography.swift`. Aceleași două fișiere, nemodificate, și în Regie: `Tools/regie/Sources/regie/Fonts/` (cu `OFL.txt`), resursă a țintei `regie`, înregistrate la pornire în `RegieStyle.swift`
- Schimbări: niciuna, fișierele sunt cele originale
- Folosire: titluri, numere mari și etichete de buton; textul de citit rămâne în fontul sistemului
