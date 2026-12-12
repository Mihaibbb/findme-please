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
| Testele pieselor de mai sus, din `bitchatTests/` | `Tests/FriendFinderKitTests/Bluetooth/`, `Support/BLEEngineManualScheduler.swift` | Două așteptări adaptate la valorile relaxate |

Căile din coloana a doua sunt relative la `FriendFinderKit/Sources/FriendFinderKit/`, dacă nu încep cu `Tests/`.
