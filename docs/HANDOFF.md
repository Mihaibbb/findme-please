# Integrarea FriendFinderKit în aplicația Nibiru

Documentul descrie cum se adaugă modulul de găsire a prietenilor într-o aplicație iOS existentă. Arată și ce s-a verificat pe telefoane și ce nu. Pașii se urmează în ordine, de sus în jos.

## 1. Ce face modulul

FriendFinderKit îi arată unui vizitator distanța și direcția până la prietenii din grupul lui. Fiecare telefon își trimite poziția criptată la 3 secunde prin Bluetooth, direct către telefoanele din apropiere, și la 20 de secunde pe internet, printr-un server. Un telefon cu semnal urcă pe internet și pachetele auzite prin Bluetooth de la telefoanele fără semnal. În acest rol, telefonul se numește **punte**.

Termeni folosiți mai departe:

- **Grup:** oamenii care își văd pozițiile unii altora. Toți au aceeași **cheie de grup**, 32 de octeți aleatorii, transmiși doar prin codul QR.
- **`GroupTag`:** un identificator de 8 octeți derivat din cheia grupului. Serverul îl vede, dar din el nu poate afla cheia sau membrii.
- **Pachet:** un bloc criptat de 76–103 octeți. Conține o poziție, un nume sau un ping. Serverul nu îl poate citi.
- **Legătură:** o conexiune Bluetooth deschisă între două telefoane.

Aplicația gazdă trebuie să dea modulului:

1. cheile din `Info.plist` și modurile de fundal (pasul 2);
2. crearea modulului la lansare, sincron (pasul 4);
3. un transport pe internet către backend-ul Nibiru: două rute HTTPS și o clasă Swift cu două metode (secțiunea 4);
4. ecranele: afișarea și scanarea codului QR, stratul de prieteni pe hartă sau o busolă, explicațiile dinaintea cererilor de permisiune;
5. numele afișat al utilizatorului, din contul Nibiru;
6. notificarea locală la un ping primit; modulul emite doar evenimentul.

Bluetooth-ul, poziția GPS, nivelul bateriei, criptarea, păstrarea grupului în Keychain și ritmul de trimitere rămân în modul.

## 2. Cerințe

| Ce | Valoare |
| --- | --- |
| iOS | 17 sau mai nou |
| Swift Package Manager | `swift-tools-version: 5.10`, deci Xcode 15.3 sau mai nou. Verificat cu Xcode 26.4.1 |
| Mod de limbaj | Swift 5, cu verificare strictă de concurență. Se poate folosi dintr-o aplicație în modul Swift 6 |
| Cont Apple | Niciun entitlement plătit. Doar chei în `Info.plist` |
| Produs de legat | **`FriendFinderKit`**, singurul |

Pachetul `FriendFinderKit/Package.swift` are două biblioteci:

| Produs | Ce conține | Îl legați? |
| --- | --- | --- |
| `FriendFinderKit` | Tot modulul. Depinde doar de framework-urile Apple | **Da** |
| `FriendFinderNostr` | Transportul pe internet al demo-ului, peste relee Nostr publice. Include cod C vendorizat (`libsecp256k1`, licență MIT, în `FriendFinderKit/Sources/CLibSecp256k1/`) | **Nu.** Îl înlocuiește transportul vostru, din secțiunea 4 |

Dacă legați doar `FriendFinderKit`, codul C nu ajunge în aplicație.

## 3. Integrarea, pas cu pas

Exemplele de mai jos urmează aplicația demo: `FriendFinderDemo/Sources/App/AppDelegate.swift`, `Composition.swift` și `AppModel.swift`. Exemplele folosesc și nume care țin de aplicația gazdă și nu există în pachet; pe acestea le scrieți voi: `NibiruFlags`, `NibiruInternetTransport`, `account`, `latestStatus`, `FriendsMapOverlay`, `showOpenSettingsPrompt`, `showQRCode`, `showJoinedMessage`, `showError` și `scheduleLocalNotification`. Fiecare e marcat în cod cu „codul vostru”.

### Pasul 1 · Adăugați pachetul

În Xcode: **File → Add Package Dependencies…**. Alegeți **Add Local…** și folderul `FriendFinderKit`, sau adresa Git a depozitului, dacă pachetul e publicat. La **Add to Target**, bifați doar produsul `FriendFinderKit` pentru ținta aplicației.

Într-un `Package.swift` propriu:

```swift
dependencies: [
    .package(path: "../findme-please/FriendFinderKit")
],
targets: [
    .target(
        name: "NibiruFriends",
        dependencies: [.product(name: "FriendFinderKit", package: "FriendFinderKit")]
    )
]
```

### Pasul 2 · Info.plist și modurile de fundal

Adăugați în `Info.plist`-ul aplicației (modelul e `FriendFinderDemo/Config/Info.plist`):

| Cheie | La ce folosește |
| --- | --- |
| `NSBluetoothAlwaysUsageDescription` | Schimbul de poziții prin Bluetooth cu telefoanele din apropiere |
| `NSLocationWhenInUseUsageDescription` | Poziția proprie, cu aplicația deschisă |
| `NSLocationAlwaysAndWhenInUseUsageDescription` | Poziția proprie, și cu aplicația în fundal sau telefonul blocat |
| `NSCameraUsageDescription` | Scanarea codului QR. Necesară doar dacă scanarea se face în aplicație |
| `UIBackgroundModes` | Lista de mai jos |

Modurile de fundal și locația „Always” trebuie justificate la review-ul App Store. Textul pentru recenzent e în secțiunea 5, „Review-ul App Store”.

Valorile din `UIBackgroundModes`:

| Valoare | De ce |
| --- | --- |
| `bluetooth-central` | Telefonul caută și se conectează la alte telefoane și cu aplicația în fundal |
| `bluetooth-peripheral` | Telefonul se anunță și primește conexiuni și cu aplicația în fundal |
| `location` | Poziția se actualizează în fundal |

```xml
<key>UIBackgroundModes</key>
<array>
    <string>bluetooth-central</string>
    <string>bluetooth-peripheral</string>
    <string>location</string>
</array>
<key>NSBluetoothAlwaysUsageDescription</key>
<string>Aplicația folosește Bluetooth ca să afle poziția prietenilor din grup, chiar și fără internet.</string>
<key>NSLocationWhenInUseUsageDescription</key>
<string>Aplicația folosește locația ta ca să le arate prietenilor din grup unde ești și să-ți indice direcția spre ei.</string>
<key>NSLocationAlwaysAndWhenInUseUsageDescription</key>
<string>Aplicația folosește locația ta și când e în fundal, ca prietenii din grup să te poată găsi.</string>
<key>NSCameraUsageDescription</key>
<string>Aplicația folosește camera ca să scaneze codul QR al unui grup.</string>
```

Pachetul nu are un fișier `PrivacyInfo.xcprivacy`. Modulul folosește `UserDefaults`, care e un API cu motiv declarat la Apple. Adăugați în manifestul de confidențialitate al aplicației categoria `NSPrivacyAccessedAPICategoryUserDefaults`, cu motivul `CA92.1`, dacă nu există deja.

### Pasul 3 · Ce face modulul singur, fără să cereți

Trei efecte se văd din afara modulului:

- pornește `UIDevice.current.isBatteryMonitoringEnabled`, ca să trimită nivelul bateriei;
- cu aplicația în fundal, iOS afișează indicatorul albastru de locație în bara de stare;
- scrie în `UserDefaults.standard` cheia `app.findme.FriendFinderKit.installed`. Dacă aplicația șterge această cheie, la următoarea lansare modulul crede că a fost reinstalat și șterge grupul din Keychain.

### Pasul 4 · Creați modulul la lansare, o singură dată

Apelați `FriendFinderFactory.make` **sincron**, din `application(_:didFinishLaunchingWithOptions:)`, și păstrați rezultatul cât trăiește procesul.

Motivul e **state restoration**: iOS poate reporni aplicația în fundal, fără ecran, când un telefon din grup apare prin Bluetooth. Repornirea reușește doar dacă managerii Bluetooth ai modulului există până la sfârșitul acestei funcții. Dacă modulul rula într-un grup înainte, își reia singur activitatea în interiorul lui `make`, fără să ceară nicio permisiune. Un modul creat mai târziu, de exemplu la deschiderea hărții, pierde aceste reporniri. Două module create în același proces își încurcă managerii Bluetooth.

UIKit:

```swift
import UIKit
import FriendFinderKit

final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// nil când funcția e oprită de la distanță.
    private(set) var friendFinder: (any FriendFinder)?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        guard NibiruFlags.isFriendFinderEnabled else { return true }   // codul vostru, citit sincron
        let finder = FriendFinderFactory.make(internet: NibiruInternetTransport())   // codul vostru, secțiunea 4
        friendFinder = finder
        if finder.currentInvite() != nil {
            Task { try? await finder.start() }
        }
        return true
    }
}
```

SwiftUI: folosiți un `AppDelegate` ca mai sus, legat cu `@UIApplicationDelegateAdaptor`, ca în `FriendFinderDemo/Sources/App/FriendFinderDemoApp.swift`.

`FriendFinderFactory.make(configuration:internet:)` primește doi parametri. Amândoi au valori implicite, deci oricare poate lipsi din apel:

- `configuration`: o `FriendFinderConfiguration`; implicit `FriendFinderConfiguration()`. Valorile implicite sunt cele folosite la testele din secțiunea 6; nu le schimbați fără motiv. `keychainService` se alege o singură dată, înainte de prima versiune publicată: o schimbare ulterioară pierde grupurile existente.
- `internet`: transportul vostru, descris în secțiunea 4; implicit `nil`, adică doar Bluetooth. Până scrieți transportul, chemați `FriendFinderFactory.make()` fără acest parametru.

Apelul `start()` de la lansare repornește modulul când există un grup. E sigur să fie chemat și dacă modulul rulează deja. Dacă utilizatorul a oprit funcția din setările voastre, nu-l chemați.

**Comutatorul de la distanță.** `NibiruFlags.isFriendFinderEnabled` din exemplul de mai sus e un comutator al vostru, care trebuie să poată opri funcția fără o versiune nouă a aplicației, de exemplu dacă App Review respinge modurile de fundal.

- Cu comutatorul oprit la lansare, nu creați modulul deloc. Nimic nu pornește.
- Dacă comutatorul se oprește în timp ce modulul rulează, chemați `stop()`.
- Valoarea comutatorului se citește sincron, din memoria locală a aplicației. La o repornire în fundal, făcută de iOS, rețeaua poate lipsi.

### Pasul 5 · Numele afișat

```swift
finder.setDisplayName(account.firstName)   // codul vostru: numele din contul Nibiru
```

Numele are cel mult 24 de octeți UTF-8; restul se taie. Setați-l înainte de `createGroup()`, fiindcă invitația poartă numele celui care o arată.

### Pasul 6 · Pornirea: `start()`

`start()` cere permisiunile și pornește Bluetooth-ul, poziția și trimiterea.

- La prima pornire apar cererile de Bluetooth și de locație „While Using”. După ce utilizatorul acceptă locația, modulul cere imediat „Always”. Puneți explicațiile (secțiunea 5) **înainte** de primul `start()`.
- `start()` nu așteaptă răspunsul la cereri. Un refuz dat în acel moment apare mai târziu în fluxul `status`: `status.bluetooth == .unauthorized` sau `status.location == .denied`.
- `start()` aruncă `FriendFinderError.locationUnauthorized` când locația e deja refuzată și `FriendFinderError.bluetoothUnauthorized` când refuzul Bluetooth e deja cunoscut. Nu aruncă alte erori.
- Dacă modulul rulează deja, `start()` nu aruncă nicio eroare. Doar citește din nou starea permisiunilor și o publică în fluxul `status`.
- Pornit fără grup, telefonul doar retransmite pachetele altora.

```swift
func turnOn(_ finder: any FriendFinder) async {
    do {
        try await finder.start()
    } catch FriendFinderError.locationUnauthorized, FriendFinderError.bluetoothUnauthorized {
        showOpenSettingsPrompt()   // codul vostru: deschide UIApplication.openSettingsURLString
    } catch {
        assertionFailure("start() nu aruncă alte erori: \(error)")
    }
}
```

Când aplicația revine în prim-plan, reîncercați dacă există un grup și modulul nu rulează. Utilizatorul poate să fi reparat permisiunea din Settings între timp. Demo-ul face asta în `AppModel.retryStartIfNeeded()`:

```swift
if finder.currentInvite() != nil, !latestStatus.isRunning {   // codul vostru: latestStatus e ultima valoare din finder.status
    Task { try? await finder.start() }
}
```

### Pasul 7 · Împerecherea prin cod QR

Cel care creează grupul afișează un cod QR; ceilalți îl scanează. Generarea și scanarea codului sunt ale aplicației gazdă. Demo-ul are un exemplu în `FriendFinderDemo/Sources/Components/QRCodeView.swift` (generare cu CoreImage) și `QRScannerView.swift` (scanare cu `AVCaptureMetadataOutput`).

Crearea unui grup:

```swift
let invite = finder.createGroup()     // părăsește grupul curent, dacă există
showQRCode(text: invite.qrPayload)    // codul vostru; textul începe cu "ffk1:"
Task { try? await finder.start() }
```

Intrarea într-un grup, după scanare:

```swift
do {
    let invite = try GroupInvite(qrPayload: scannedText)
    try finder.join(invite)           // părăsește grupul curent, dacă există
    showJoinedMessage(inviter: invite.inviterName)   // codul vostru: „Ai intrat în grupul Anei”
    Task { try? await finder.start() }
} catch FriendFinderError.invalidInvite {
    showError("Codul nu e un cod de grup valid.")   // codul vostru
} catch {
    showError("Nu am putut intra în grup.")         // codul vostru
}
```

Pentru al treilea membru, oricine din grup poate arăta din nou codul: `finder.currentInvite()?.qrPayload`. Scanarea aceluiași cod de două ori nu schimbă nimic.

Textul codului QR conține cheia grupului. Nu îl scrieți în jurnale și nu îl trimiteți la server. `print(invite)` afișează `<redacted>` în locul cheii, dar `qrPayload` o conține.

### Pasul 8 · Citirea fluxurilor

Modulul dă datele prin cinci fluxuri `AsyncStream`: `friends`, `me`, `status`, `diagnostics` și `events`. **Fiecare acces la proprietate întoarce un flux nou**, care începe cu valoarea curentă și continuă cu schimbările. Două ecrane pot citi același flux fără să-și ia valorile unul altuia. Excepție: `events` nu are o valoare curentă și dă doar evenimentele de după abonare.

SwiftUI, cu `.task`, care oprește citirea când ecranul dispare:

```swift
import SwiftUI
import FriendFinderKit

struct FriendsLayer: View {
    let finder: any FriendFinder
    @State private var friends: [FriendState] = []
    @State private var me = SelfState()

    var body: some View {
        FriendsMapOverlay(friends: friends, me: me)   // codul vostru
            .task { for await value in finder.friends { friends = value } }
            .task { for await value in finder.me { me = value } }
    }
}
```

În UIKit, păstrați `Task`-ul care citește fluxul și anulați-l în `viewDidDisappear`.

Modulul și toate tipurile lui de date sunt `Sendable`. Metodele și fluxurile se pot folosi de pe orice fir, inclusiv din cod `@MainActor`, de exemplu dintr-un model `@Observable` marcat `@MainActor`. `SelfState()` creează o stare goală, cu toate câmpurile `nil`, potrivită ca valoare inițială.

Ce conține fiecare flux:

| Flux | Tip | Conține |
| --- | --- | --- |
| `friends` | `[FriendState]` | Membrii grupului, fără telefonul propriu. Un membru neauzit de o oră dispare din listă. Cel mult 64 de membri |
| `me` | `SelfState` | Poziția, precizia și orientarea telefonului propriu |
| `status` | `FriendFinderStatus` | Permisiuni, Bluetooth, internet, număr de legături, pauză, grup |
| `diagnostics` | `Diagnostics` | Detalii pentru un ecran de depanare (secțiunea 9) |
| `events` | `FriendFinderEvent` | Pinguri primite |

### Pasul 9 · Distanța și direcția

Funcțiile din `Geo` sunt pure și lucrează cu `Coordinate`:

```swift
/// Distanța în metri și unghiul cu care se rotește săgeata, sau nil fără poziții.
func arrow(to friend: FriendState, me: SelfState) -> (meters: Double, angle: Double)? {
    guard let target = friend.coordinate, let mine = me.coordinate else { return nil }
    let meters = Geo.distanceMeters(from: mine, to: target)
    let bearing = Geo.bearingDegrees(from: mine, to: target)                   // 0..<360, față de nordul geografic
    let angle = Geo.relativeAngle(bearing: bearing, heading: me.headingDegrees ?? 0)   // -180..<180
    return (meters, angle)
}
```

Unghiul se măsoară în sensul acelor de ceasornic, față de direcția în care e îndreptat telefonul. 0 înseamnă drept înainte, 90 la dreapta, −90 la stânga, iar valorile apropiate de ±180 înseamnă în spate. În SwiftUI, `.rotationEffect(.degrees(angle))` rotește corect o săgeată desenată cu vârful în sus. Pentru o etichetă de text:

```swift
func directionText(angle: Double) -> String {
    switch angle {
    case -20..<20: return "În față"
    case 20..<160: return "Spre dreapta"
    case -160 ..< -20: return "Spre stânga"
    default: return "În spate"
    }
}
```

- Când `me.headingDegrees` e `nil`, telefonul nu dă orientarea. Unghiul e atunci față de nord; arătați un reper de nord, cum face demo-ul în `FriendFinderDemo/Sources/Screens/CompassScreen.swift`.
- Când distanța e mai mică decât suma preciziilor GPS ale celor două telefoane (`friend.accuracyMeters + me.accuracyMeters`), săgeata arată zgomot. Afișați atunci un mesaj de tipul „E aproape, uită-te în jur”. Ambele precizii sunt opționale (`Double?`). Când lipsește una, precizia nu se cunoaște: arătați săgeata și distanța, fără mesaj.

### Pasul 10 · Vechimea poziției

`FriendState.updatedAt` e ora poziției GPS din spatele coordonatei, nu ora la care a sosit pachetul. `friend.freshness(at:)` o clasifică:

| Valoare | Vârsta poziției |
| --- | --- |
| `.live` | sub 60 s |
| `.recent` | între 60 s și 600 s |
| `.old` | peste 600 s |
| `nil` | nicio poziție: nu a sosit încă, sau prietenul e în pauză |

```swift
func freshnessText(for friend: FriendState, now: Date) -> String {
    if friend.isPaused { return "În pauză" }
    switch friend.freshness(at: now) {
    case .live?: return "Acum"
    case .recent?: return "Acum câteva minute"
    case .old?: return "Poziție veche"
    case nil: return "Fără poziție încă"
    }
}
```

Vechimea crește și fără valori noi în flux. Recalculați-o periodic, de exemplu cu `TimelineView(.periodic(from: .now, by: 1))`.

Dacă schimbați pragurile în `FriendFinderConfiguration.freshness`, dați-le explicit: `friend.freshness(at: now, thresholds: configuration.freshness)`. Fără parametru se folosesc 60 s și 600 s.

`FriendState.source` arată cum a sosit ultimul pachet: `.bluetooth` (direct), `.internet` sau `.bridge` (urcat pe internet de un alt telefon, prin Bluetooth).

### Pasul 11 · Ping („Vino la mine”)

Trimiterea:

```swift
Task { await finder.ping(friend.id) }
```

Primirea, într-un loc care trăiește cât aplicația, de exemplu lângă modul:

```swift
Task {
    for await event in finder.events {
        if case let .pingReceived(from: _, name: name, at: _) = event {
            scheduleLocalNotification(title: "\(name) te caută")   // codul vostru, cu UNUserNotificationCenter
        }
    }
}
```

Notificarea locală și permisiunea pentru notificări sunt ale aplicației gazdă. Modulul emite doar evenimentul.

### Pasul 12 · Pauza

```swift
finder.setSharing(false, until: Date().addingTimeInterval(15 * 60))   // pauză 15 minute, apoi reluare automată
finder.setSharing(false, until: Date().addingTimeInterval(3600))   // pauză o oră, apoi reluare automată
finder.setSharing(false, until: nil)                               // pauză până la reluare manuală
finder.setSharing(true, until: nil)                                // reluare
finder.setSharing(true, until: Date().addingTimeInterval(7200))    // partajare două ore, apoi pauză
```

În pauză, telefonul trimite în continuare pachete, dar fără coordonate. Ceilalți văd `isPaused == true` și `coordinate == nil`. Setarea, cu ora ei, rămâne și după o repornire a aplicației. Starea curentă e în `status.isSharing` și `status.sharingResumesAt`.

Fiecare apel înlocuiește complet setarea anterioară, cu tot cu ora ei. De exemplu, `setSharing(true, until: nil)` reia partajarea și anulează o reluare programată. Nu dați o oră din trecut: modulul trece atunci setarea în starea opusă la următoarea verificare, după câteva secunde.

### Pasul 13 · Ieșirea din grup și oprirea

```swift
finder.leaveGroup()   // uită cheia și lista de prieteni
finder.stop()         // oprește Bluetooth-ul, locația și trimiterea
```

Ordinea celor două apeluri nu contează; rezultatul e același.

`leaveGroup()` nu anunță pe nimeni. Ceilalți văd poziția îmbătrânind; după o oră, membrul dispare din lista lor.

`stop()` oprește modulul și pentru relansările următoare: când iOS repornește aplicația în fundal, modulul nu mai pornește singur. Pornește din nou doar când aplicația cheamă `start()`, de exemplu codul de la pasul 4, la o lansare cu comutatorul pornit. `stop()` nu șterge grupul.

La deconectarea din contul Nibiru, chemați ambele, ca grupul să nu treacă la următorul utilizator al telefonului.

## 4. Transportul pe internet al aplicației gazdă

Modulul nu știe nimic despre backend. Îi dați o clasă care respectă protocolul `InternetTransport`:

```swift
public protocol InternetTransport: Sendable {
    func publish(_ packet: Data, group: GroupTag) async throws
    func fetch(group: GroupTag, since: Date) async throws -> [Data]
}
```

- `publish` urcă un pachet pentru grupul `group`. Se întoarce după ce serverul l-a păstrat; altfel aruncă.
- `fetch` întoarce pachetele păstrate pentru `group` de la momentul `since` încoace. Poate conține duplicate.

### Ce face serverul

| Regulă | Detaliu |
| --- | --- |
| Ce păstrează | Pentru fiecare `GroupTag`: octeții fiecărui pachet, exact cum au venit, și ora primirii |
| Cât timp | Cel mult 10 minute per pachet, apoi șterge. Fără istoric și fără copii de rezervă |
| Ce întoarce | Pachetele aceluiași `GroupTag` primite la sau după `since`, cele mai vechi primele. Serverul scade 30 s din `since` înainte de comparație, ca marjă pentru diferența dintre ceasul telefonului și al serverului; duplicatele rezultate nu strică. Transportul din aplicație trimite `since` neschimbat |
| Mărime | 76–103 octeți per pachet. Respingeți ce trece de 256 de octeți |
| Răspuns | Modulul se uită la cel mult 1.000 de pachete dintr-un răspuns și aruncă pachetele mai vechi de 10 minute |
| Duplicate | Același pachet poate veni de mai multe ori, de la telefoane diferite. Serverul le poate păstra pe toate sau le poate elimina după octeți identici |

Serverul **nu are voie**:

- să modifice octeții unui pachet;
- să păstreze pachete peste 10 minute sau să țină un istoric al lor;
- să lege în jurnale un `GroupTag` de un cont sau de o adresă IP mai mult decât cere limitarea traficului;
- să refuze un pachet fiindcă cel care îl urcă nu e membru al grupului. O punte urcă pachetele oricărui grup auzit prin Bluetooth, iar serverul nu are cum să afle membrii.

### Volum per telefon

| Operație | Ritm |
| --- | --- |
| `publish`, poziția proprie | la 20 s și la o deplasare de peste 20 m |
| `publish`, profilul (numele) | la 60 s |
| `fetch` | la 5 s, cât aplicația rulează și e într-un grup |
| `publish` ca punte | cel mult 5 pe secundă (rafală de 20), 2 pe secundă pentru un `GroupTag` (rafală de 6), o poziție pe membru la 10 s |

Prima cerere `fetch` după pornire cere ultimele 10 minute. Modulul ține cel mult 4 publicări proprii și 20 de publicări de punte în desfășurare simultan; ce depășește se aruncă. Pentru serverul vostru, asta înseamnă cereri mici și dese, nu volum de date.

### Erori

- Aruncați orice `Error` la un eșec: rețea, cod HTTP în afara 2xx, răspuns de nedecodat. Textul erorii apare în `Diagnostics.lastInternetError`.
- Nu reîncercați în transport. Modulul nu reia un pachet eșuat; poziția următoare îl înlocuiește.
- Un apel fără răspuns în 15 s e socotit eșuat.
- După 3 eșecuri la rând, sau 60 s fără niciun succes, modulul consideră internetul indisponibil (`status.internetReachable == false`) și încearcă o urcare la 10 s.

### Autentificare și limitarea traficului

Sunt treaba aplicației gazdă. Rutele pot folosi autentificarea existentă a aplicației. Limitele de trafic trebuie să lase să treacă ritmurile din tabelul de mai sus, inclusiv rafalele unei punți.

### Exemplu cu `URLSession`

Două rute imaginare, relative la adresa de bază `https://api.nibiru.example/friend-finder/v1/`:

```
POST groups/{tag}/packets                          corp: octeții pachetului
GET  groups/{tag}/packets?since={milisecunde Unix}  răspuns: ["<pachet în base64>", ...]
```

`{tag}` e `group.hexString`, 16 caractere hexazecimale.

```swift
import Foundation
import FriendFinderKit

struct NibiruInternetTransport: InternetTransport {
    let baseURL: URL
    let session: URLSession
    /// Tokenul contului Nibiru, sau nil fără cont.
    let accessToken: @Sendable () async -> String?

    init(
        baseURL: URL = URL(string: "https://api.nibiru.example/friend-finder/v1/")!,
        session: URLSession = .shared,
        accessToken: @escaping @Sendable () async -> String? = { nil }
    ) {
        self.baseURL = baseURL
        self.session = session
        self.accessToken = accessToken
    }

    func publish(_ packet: Data, group: GroupTag) async throws {
        var request = await makeRequest(url: packetsURL(group))
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = packet
        let (_, response) = try await session.data(for: request)
        try check(response)
    }

    func fetch(group: GroupTag, since: Date) async throws -> [Data] {
        var components = URLComponents(url: packetsURL(group), resolvingAgainstBaseURL: false)!
        let millis = Int64((since.timeIntervalSince1970 * 1000).rounded(.down))
        components.queryItems = [URLQueryItem(name: "since", value: String(millis))]
        let request = await makeRequest(url: components.url!)
        let (data, response) = try await session.data(for: request)
        try check(response)
        return try JSONDecoder().decode([String].self, from: data).compactMap { Data(base64Encoded: $0) }
    }

    private func packetsURL(_ group: GroupTag) -> URL {
        baseURL.appendingPathComponent("groups/\(group.hexString)/packets")
    }

    private func makeRequest(url: URL) async -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        if let token = await accessToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
    }
}
```

## 5. Permisiuni și App Store

### Ce îi spuneți utilizatorului înainte de fiecare cerere

iOS arată o singură dată fiecare cerere de permisiune. Un refuz se poate repara doar din Settings. Puneți un ecran al vostru înainte de primul `start()`, cu câte o propoziție pentru fiecare cerere care urmează:

| Cerere | Când apare | Ce explicați |
| --- | --- | --- |
| Bluetooth | la primul `start()` | Telefoanele din grup își trimit poziția direct, unul altuia, și fără semnal |
| Locație „While Using” | la primul `start()` | Prietenii văd unde ești, iar tu vezi săgeata spre ei |
| Locație „Always” | imediat după ce utilizatorul acceptă „While Using” | Prietenii te găsesc și când telefonul e blocat în buzunar |
| Camera | când deschideți scanerul de QR | Scanarea codului de grup |
| Notificări | când decideți voi | Afli când un prieten te caută |

### De ce „Always”

Fără „Always”, poziția se actualizează doar după ce aplicația a fost deschisă. După o repornire în fundal făcută de iOS, telefonul retransmite pachetele altora, dar nu mai are poziție proprie nouă până la deschiderea aplicației. Un utilizator care refuză „Always” rămâne vizibil cât timp aplicația a fost deschisă de la ultima repornire.

### Review-ul App Store

- **Bluetooth în fundal** (`bluetooth-central`, `bluetooth-peripheral`): schimbul de poziții criptate cu telefoanele membrilor grupului aflate în apropiere, cu telefonul blocat și fără rețea mobilă. Fără fundal, funcția nu merge cu telefonul în buzunar.
- **Locație în fundal** (`location`, „Always”): prietenii din grup văd poziția utilizatorului cât timp partajarea e pornită. Utilizatorul o poate opri oricând cu pauza. Indicatorul albastru din bara de stare arată când locația e folosită în fundal.
- Pregătiți un video scurt cu fluxul complet și o notă pentru recenzent. Funcția stă în spatele comutatorului de la distanță (pasul 4), ca o respingere să nu blocheze restul aplicației.

### Etichetele de confidențialitate

Ce pleacă de pe telefon:

| Dată | Cum |
| --- | --- |
| Poziția exactă, ora ei, precizia | Criptată cu cheia grupului; serverul nu o poate citi |
| Numele afișat | Criptat la fel |
| Nivelul bateriei | Criptat la fel |
| `GroupTag`, adresa IP, contul care face cererea | În clar, pentru server |

Pozițiile și numele ajung pe server, dar criptate cu o cheie pe care serverul nu o are. Nu e sigur că Apple le consideră date „colectate” în App Store Connect; decizia aparține responsabilului de confidențialitate al aplicației. Varianta prudentă: **Precise Location** și **Name**, folosite pentru **App Functionality**.

### Utilizatori sub 16 ani

Consimțământul pentru locație cere acordul părintelui sub 16 ani. Până la o soluție juridică, porniți funcția doar pentru conturile cu vârsta de cel puțin 16 ani: nu creați modulul și nu afișați intrarea în meniu pentru ceilalți.

## 6. Ce e verificat și ce nu

### Verificat pe 12 dec 2026

Configurația: un iPhone 15 Pro cu iOS 26.6.2 și un Mac care rula același motor prin `Tools/ffnode`, la circa 1 m distanță; Xcode 26.4.1; semnare cu un cont Apple gratuit (Personal Team).

- Aplicația demo se compilează, se semnează și se instalează cu un cont Apple gratuit. Nu folosește nicio capabilitate plătită.
- Legăturile Bluetooth se deschid în 1–4 s după ce ambele părți rulează. Limita de scriere raportată pe fiecare legătură e de 512 octeți; cel mai mare cadru are 102 octeți.
- Pozițiile, numele și nivelul bateriei, criptate, ajung în ambele sensuri, câte un pachet la 3 s. Într-o probă de 10 minute, cu telefonul blocat cea mai mare parte a timpului: 207 pachete, cel mai lung gol 3,4 s, nicio eroare de decriptare, nicio legătură pierdută.
- După ce nodul de pe Mac s-a oprit circa 10 s și a repornit, legătura s-a redeschis în 1,4 s.
- O pauză pornită pe o parte s-a văzut pe cealaltă în cel mult un pachet.
- Testele unitare ale pachetului trec pe macOS: 528 la data scrierii, inclusiv biblioteca Nostr.
- Un test pe cele patru relee Nostr publice, rulat de pe Mac, a acceptat și a întors pachete în 0,2–1,1 s; `relay.damus.io` a pierdut câte o conexiune la fiecare rulare.

### Neverificat

Tot restul, pe telefoane:

- raza: 20 m, telefon în buzunar, corpuri între telefoane;
- două iPhone-uri între ele;
- două iPhone-uri blocate care se descoperă unul pe altul;
- retransmisia pe mai mult de un salt, pe radiouri reale;
- puntea și drumul pe internet între telefoane reale;
- pingul („Vino la mine”) pe telefoane;
- repornirea făcută de iOS după ce a închis aplicația (state restoration);
- comportamentul după o repornire a telefonului, înainte de prima deblocare;
- consumul de baterie;
- mulțimile;
- Android, care nu există încă.

Pașii de test pe telefoane sunt în `docs/TESTS_DEVICE.md`.

## 7. Limite cunoscute și proprietăți de securitate

- **Cheie comună.** Toți membrii au aceeași cheie. Oricine din grup poate citi pozițiile tuturor.
- **Expeditorul nu e autentificat în grup.** Un membru poate trimite pachete în numele altui membru.
- **Codul QR fotografiat.** Cine are o poză a codului poate citi și trimite pachete cât timp există grupul. Singura revocare e un grup nou: `createGroup()` și scanarea noului cod de către toți.
- **`GroupTag` fix.** Rămâne același cât trăiește grupul. Un observator poate lega între ele pachetele aceluiași grup, fără să le citească.
- **Lungimea pachetului** arată tipul lui (poziție, nume, ping) și lungimea numelui.
- **Releele din demo văd adresele IP** ale telefoanelor care publică sub un `GroupTag`. Cu backend-ul Nibiru, serverul vostru vede același lucru.
- **Puntea merge doar spre internet.** Un telefon cu semnal urcă ce aude prin Bluetooth, dar nu coboară prin Bluetooth ce vine de pe internet. Un ping ajunge la un prieten fără semnal doar prin Bluetooth.
- **Nimic nu se citește de pe internet cu aplicația suspendată.** Pozițiile venite pe internet apar la revenirea aplicației în prim-plan. Bluetooth-ul și locația continuă în fundal.
- **Ceasul.** Un telefon cu ora greșită cu peste 120 s nu e văzut de ceilalți. Ora trebuie să rămână pe **Set Automatically**.
- **Închiderea forțată** (gestul de aruncare în sus din comutatorul de aplicații) oprește totul până când utilizatorul deschide din nou aplicația. iOS nu mai repornește aplicația pentru Bluetooth.
- **Instalările cu cont Apple gratuit** expiră după 7 zile; privește doar aplicația demo, nu o aplicație distribuită prin App Store.
- **Raza retransmisiei poate scădea.** Fiecare pachet poate fi retransmis de un număr limitat de ori, iar un telefon păstrează doar prima copie primită dintr-un pachet. Dacă prima copie a trecut deja prin multe telefoane, ea nu mai poate merge departe, iar o copie sosită mai târziu, pe un drum mai scurt, e ignorată deși ar fi ajuns mai departe.

## 8. Referința interfeței publice

Toată interfața publică stă în `FriendFinderKit/Sources/FriendFinderKit/API/`, plus `GroupInvite.qrPayload` și `GroupInvite(qrPayload:)` în `FriendFinderKit/Sources/FriendFinderKit/Crypto/GroupInvite+QR.swift`. Comentariile din aceste fișiere sunt documentația de detaliu.

### `FriendFinder` (protocol)

| Membru | Ce face |
| --- | --- |
| `start() async throws` | Cere permisiunile și pornește transporturile. Aruncă `FriendFinderError` |
| `stop()` | Oprește transporturile și locația; modulul nu se mai reia singur la relansare |
| `createGroup() -> GroupInvite` | Părăsește grupul curent și creează unul nou |
| `join(_ invite: GroupInvite) throws` | Intră în grupul invitației, părăsind grupul curent |
| `leaveGroup()` | Părăsește grupul; nu face nimic fără grup |
| `currentInvite() -> GroupInvite?` | Invitația grupului curent, pentru reafișarea codului QR; `nil` fără grup |
| `setDisplayName(_ name: String)` | Numele văzut de ceilalți |
| `friends: AsyncStream<[FriendState]>` | Membrii și ultima lor stare |
| `me: AsyncStream<SelfState>` | Poziția și orientarea proprii |
| `events: AsyncStream<FriendFinderEvent>` | Evenimente unice, fără valoare curentă |
| `status: AsyncStream<FriendFinderStatus>` | Permisiuni, conectivitate, grup |
| `diagnostics: AsyncStream<Diagnostics>` | Detalii tehnice |
| `ping(_ friend: FriendID) async` | Trimite un ping unui membru |
| `setSharing(_ on: Bool, until: Date?)` | Pauză sau partajare, cu oră de schimbare opțională |
| `setMeetingPoint(_ point: Coordinate)` | Există, dar nu face nimic |
| `sendSOS() async` | Există, dar nu face nimic |

### Construire și configurare

| Tip sau membru | Ce face |
| --- | --- |
| `FriendFinderFactory.make(configuration:internet:) -> any FriendFinder` | Creează modulul; o dată, sincron, la lansare |
| `FriendFinderConfiguration()` | Configurarea implicită |
| `.bluetoothSendInterval` | Secunde între poziții pe Bluetooth; 3 |
| `.internetSendInterval` | Secunde între poziții pe internet; 20 |
| `.internetMoveThresholdMeters` | Deplasarea care grăbește o publicare; 20 m |
| `.internetFetchInterval` | Secunde între citiri de pe internet; 5 |
| `.profileEveryNthPosition` | Un profil (nume) cu fiecare a N-a poziție; 20 |
| `.freshness` | Pragurile de vechime; `.standard` |
| `.keychainService` | Serviciul Keychain; `"app.findme.FriendFinderKit"` |
| `InternetTransport` | Protocolul transportului vostru: `publish(_:group:)`, `fetch(group:since:)` |

### Tipuri de date

| Tip | Membri |
| --- | --- |
| `FriendState` | `id: FriendID`, `name: String` (gol până sosește profilul), `coordinate: Coordinate?`, `updatedAt: Date?` (ora poziției GPS), `source: Source`, `battery: UInt8?` (0–100), `accuracyMeters: Double?`, `isPaused: Bool`, `freshness(at:thresholds:) -> Freshness?` |
| `Source` | `.internet`, `.bridge`, `.bluetooth` |
| `SelfState` | `coordinate: Coordinate?`, `accuracyMeters: Double?`, `headingDegrees: Double?` (0..<360 față de nordul geografic), `updatedAt: Date?`. `SelfState()` dă o stare cu toate câmpurile `nil` |
| `FriendFinderStatus` | `isRunning`, `bluetooth`, `location`, `internetReachable`, `nearbyLinkCount`, `isSharing`, `sharingResumesAt`, `displayName`, `group` |
| `BluetoothStatus` | `.unknown`, `.unsupported`, `.unauthorized`, `.poweredOff`, `.ready` |
| `LocationPermission` | `.notDetermined`, `.denied`, `.whenInUse`, `.always` |
| `GroupSummary` | `tag` (`GroupTag`), `myID` (`FriendID` propriu) |
| `FriendFinderEvent` | `.pingReceived(from:name:at:)` |
| `Diagnostics`, `Diagnostics.Link` | Vezi secțiunea 9 |
| `Freshness` | `.live`, `.recent`, `.old` |
| `FreshnessThresholds` | `liveMaxAge` (60 s), `recentMaxAge` (600 s), `.standard`, `freshness(ofAge:)` |
| `Coordinate` | `latitude`, `longitude`, în grade WGS-84 |
| `FriendID` | Identificatorul unui membru, aleatoriu, 8 octeți: `rawValue`, `bytes`, `description` (hex), `init(rawValue:)`, `init?(bytes:)`, `random()` |
| `GroupTag` | `rawValue`, `bytes`, `hexString` (16 caractere), `init(rawValue:)`, `init?(bytes:)` |
| `GroupInvite` | `inviterName`, `qrPayload`, `init(qrPayload:) throws`; afișat, ascunde cheia |
| `FriendFinderError` | `.invalidInvite`, `.noGroup`, `.bluetoothUnauthorized`, `.locationUnauthorized` |
| `Geo` | `distanceMeters(from:to:)`, `bearingDegrees(from:to:)`, `relativeAngle(bearing:heading:)` |

Structurile de date au și inițializatori publici cu toate câmpurile, utili pentru teste și previzualizări SwiftUI.

## 9. Depanare

### Fluxul `diagnostics`

| Câmp | Ce înseamnă |
| --- | --- |
| `links` | Legăturile Bluetooth deschise. Două telefoane pot avea două legături între ele, una în fiecare rol |
| `Link.role` | `.central`: telefonul acesta s-a conectat la celălalt. `.peripheral`: celălalt s-a conectat la acesta |
| `Link.rssi` | Puterea semnalului, în dBm. Sub −90 dBm, legătura e la limită |
| `Link.writeLimit` | Octeți per scriere pe legătură. Trebuie să fie cel puțin 102 |
| `Link.neighbourSession` | Sesiunea vecinului, după salutul de legătură. `nil` înseamnă legătură deschisă, dar încă mută |
| `framesSent`, `framesReceived` | Cadre Bluetooth trimise și primite |
| `framesRelayed` | Cadre retransmise pentru alții |
| `framesDropped` | Cadre aruncate |
| `lastBluetoothFrameAt` | Ora ultimului cadru Bluetooth primit |
| `lastInternetPacketAt`, `lastInternetPublishAt` | Ora ultimului pachet primit și a ultimei publicări reușite pe internet |
| `lastInternetError` | Textul ultimei erori a transportului vostru |
| `recentLog` | Ultimele rânduri de jurnal, fără coordonate, chei sau nume. Se pot copia într-un raport |

Aceleași rânduri ajung în jurnalul sistemului, subsistemul `app.findme.FriendFinderKit`, categoriile `bluetooth`, `mesh`, `transport`, `engine`, `location`, `crypto`. Se văd în aplicația Console de pe Mac, cu telefonul conectat.

### Simptome

**Nu apare nimeni în listă.**
Verificați pe ambele telefoane, în `status`: `isRunning == true`, `bluetooth == .ready`, `location` diferit de `.denied`, și același `group?.tag`. Taguri diferite înseamnă grupuri diferite: scanați din nou codul. Dacă `diagnostics.links` e gol, telefoanele nu se văd prin Bluetooth: apropiați-le și țineți o aplicație deschisă. Dacă există legături, dar `framesReceived` nu crește, verificați ora telefoanelor (abatere sub 120 s).

**Prietenul apare, apoi poziția îmbătrânește când telefonul lui e blocat.**
Cauze, în ordinea probabilității: lipsește permisiunea „Always” (`status.location == .whenInUse`); lipsește o valoare din `UIBackgroundModes`; aplicația a fost închisă forțat; modulul e creat după `application(_:didFinishLaunchingWithOptions:)`. Două telefoane blocate care au pierdut legătura se pot regăsi greu; acest caz e neverificat.

**`start()` aruncă.**
`FriendFinderError.locationUnauthorized`: locația e refuzată; trimiteți utilizatorul în Settings. `FriendFinderError.bluetoothUnauthorized`: Bluetooth-ul e refuzat pentru aplicație; la fel. După întoarcere, chemați din nou `start()` (pasul 6).

**Nimic nu circulă pe internet.**
Verificați că dați transportul în `FriendFinderFactory.make(internet:)`. Apoi, în `diagnostics`: `lastInternetError` arată eroarea transportului; `lastInternetPublishAt` gol înseamnă că nicio publicare n-a reușit; `lastInternetPacketAt` gol, cu publicări reușite, înseamnă că `fetch` nu întoarce nimic, de obicei din cauza filtrului `since` sau a ceasului serverului. Cu aplicația suspendată nu se citește nimic de pe internet; testați cu aplicația deschisă.

**Aplicația a fost repornită, dar nu mai partajează.**
- Modulul nu e creat sincron în `application(_:didFinishLaunchingWithOptions:)`.
- S-a chemat `stop()` înainte; după `stop()`, doar un nou `start()` repornește modulul.
- Aplicația a fost închisă forțat.
- Telefonul a fost repornit și nu a fost încă deblocat: grupul stă în Keychain, care nu se poate citi înainte de prima deblocare. Modulul reîncearcă singur la deblocare (neverificat pe telefon).
- Grupul a dispărut: aplicația a fost reinstalată, s-a schimbat `keychainService` sau s-a șters cheia din `UserDefaults` de la pasul 3.
