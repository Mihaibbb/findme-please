# Integrarea FriendFinderKit în aplicația Nibiru

Documentul descrie cum se adaugă modulul de găsire a prietenilor într-o aplicație iOS existentă. Arată și ce s-a verificat pe telefoane și ce nu. Pașii se urmează în ordine, de sus în jos.

Pe lângă găsirea prietenilor, modulul oferă acum aglomerația (câte telefoane sunt în fiecare celulă de 50 m), locurile organizatorului cu nivelul lor de aglomerație, anunțurile semnate ale organizatorului și modul de organizator. Aglomerația, locurile și statisticile cer backend-ul din `backend/`; anunțurile circulă și fără el, prin Bluetooth. Pașii 14–17 din secțiunea 3 și secțiunea 4 le descriu. Fără backend, modulul face doar ce făcea înainte: prieteni prin Bluetooth și prin internet.

## 1. Ce face modulul

FriendFinderKit îi arată unui vizitator distanța și direcția până la prietenii din grupul lui. Fiecare telefon își trimite poziția criptată la 3 secunde prin Bluetooth, direct către telefoanele din apropiere, și la 9 secunde pe internet, printr-un server. Astfel, poziția unui prieten se reîmprospătează cel puțin o dată la 15 secunde pe orice cale, iar pe internet la cel mult 10 secunde, fără latența rețelei. Un telefon cu semnal urcă pe internet și pachetele auzite prin Bluetooth de la telefoanele fără semnal. În acest rol, telefonul se numește **punte**.

Termeni folosiți mai departe:

- **Grup:** oamenii care își văd pozițiile unii altora. Toți au aceeași **cheie de grup**, 32 de octeți aleatorii, transmiși doar prin codul QR.
- **`GroupTag`:** un identificator de 8 octeți derivat din cheia grupului. Serverul îl vede, dar din el nu poate afla cheia sau membrii.
- **Pachet:** un bloc criptat de 76–103 octeți. Conține o poziție, un nume sau un ping. Serverul nu îl poate citi.
- **Legătură:** o conexiune Bluetooth deschisă între două telefoane.
- **Celulă:** un pătrat de circa 50 m pe 50 m dintr-o grilă fixă (`CrowdCell`). Aglomerația se numără pe celule.
- **Organizator:** persoana care știe codul de organizator. Codul dă cheia cu care se semnează anunțurile și jetonul pentru rutele de organizator ale backend-ului. Aplicația conține doar cheia publică.
- **Backend:** serverul din `backend/`: releu de pachete, numărare de aglomerație, locuri, anunțuri, statistici. Opțional.

Aplicația gazdă trebuie să dea modulului:

1. cheile din `Info.plist` și modurile de fundal (pasul 2);
2. crearea modulului la lansare, sincron (pasul 4);
3. un transport pe internet: fie `HTTPInternetTransport` din pachet, către backend-ul din `backend/`, fie o clasă proprie cu două metode peste serverul vostru (secțiunea 4);
4. opțional, `HTTPCrowdService` și `HTTPVenueService` (aceeași adresă de backend), pentru aglomerație, locuri, anunțuri prin backend și statistici (secțiunea 4);
5. cheia publică a organizatorului, dacă vreți anunțuri (pasul 15);
6. ecranele: afișarea și scanarea codului QR, stratul de prieteni pe hartă sau o busolă, explicațiile dinaintea cererilor de permisiune, acordul pentru aglomerație, lista de locuri, anunțurile, ecranele de organizator;
7. numele afișat al utilizatorului, din contul Nibiru;
8. notificările locale la un ping primit și la un anunț primit; modulul emite doar evenimentele.

Bluetooth-ul, poziția GPS, nivelul bateriei, criptarea, păstrarea grupului în Keychain, ritmul de trimitere, grila de aglomerație, verificarea semnăturii anunțurilor și deblocarea modului de organizator rămân în modul.

## 2. Cerințe

| Ce | Valoare |
| --- | --- |
| iOS | 17 sau mai nou |
| Swift Package Manager | `swift-tools-version: 5.10`, deci Xcode 15.3 sau mai nou. Verificat cu Xcode 26.4.1 |
| Mod de limbaj | Swift 5, cu verificare strictă de concurență. Se poate folosi dintr-o aplicație în modul Swift 6 |
| Cont Apple | Niciun entitlement plătit. Doar chei în `Info.plist` |
| Produse de legat | **`FriendFinderKit`**; plus `FriendFinderHTTP`, dacă folosiți backend-ul din `backend/` |

Pachetul `FriendFinderKit/Package.swift` are trei biblioteci:

| Produs | Ce conține | Îl legați? |
| --- | --- | --- |
| `FriendFinderKit` | Tot modulul. Depinde doar de framework-urile Apple | **Da** |
| `FriendFinderHTTP` | Clienții backend-ului din `backend/`: `HTTPInternetTransport`, `HTTPCrowdService`, `HTTPVenueService`. Depinde doar de `FriendFinderKit` și nu are cod C | **Da, dacă folosiți backend-ul din `backend/`.** Fără el, scrieți voi transportul din secțiunea 4 și nu aveți aglomerație, locuri sau statistici |
| `FriendFinderNostr` | Transportul de rezervă al demo-ului, peste relee Nostr publice. Include cod C vendorizat (`libsecp256k1`, licență MIT, în `FriendFinderKit/Sources/CLibSecp256k1/`) | **Nu.** Îl înlocuiește transportul din secțiunea 4 |

Dacă legați doar `FriendFinderKit` și `FriendFinderHTTP`, codul C nu ajunge în aplicație.

Fără `FriendFinderHTTP`, modulul rămâne complet pentru prieteni, dar `crowd`, `places` și statisticile nu au sursă (pasul 4, tabelul „Ce merge fără fiecare serviciu”).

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

Cheile de mai sus sunt singurele pe care le cere modulul. Demo-ul mai are trei chei proprii, citite de `Composition.swift` și necitite de pachet (pasul 4, „Cu și fără backend”): `FFBackendURL`, `FFBackendKey` și `FFOrganizerPublicKey`. În demo, valorile vin din variabilele de build `FF_BACKEND_URL`, `FF_BACKEND_KEY` și `FF_ORGANIZER_PUBKEY`, definite în `FriendFinderDemo/Config/Base.xcconfig` (goale) și înlocuite în `Local.xcconfig`, care nu e în depozit:

```xml
<key>FFBackendURL</key>
<string>$(FF_BACKEND_URL)</string>
<key>FFBackendKey</key>
<string>$(FF_BACKEND_KEY)</string>
<key>FFOrganizerPublicKey</key>
<string>$(FF_ORGANIZER_PUBKEY)</string>
```

În `.xcconfig`, un `//` începe un comentariu; adresa se scrie `FF_BACKEND_URL = https:/$()/<gazda>`. Demo-ul mai are în `Info.plist` `NSAppTransportSecurity` cu `NSAllowsLocalNetworking`, ca telefonul de test să poată vorbi cu un backend rulat pe Mac prin HTTP; adresele de pe internet cer HTTPS. Nu puneți această excepție într-o aplicație publicată fără motiv.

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

Semnătura, copiată din cod:

```swift
public static func make(
    configuration: FriendFinderConfiguration = FriendFinderConfiguration(),
    internet: (any InternetTransport)? = nil,
    crowd: (any CrowdService)? = nil,
    venue: (any VenueService)? = nil
) -> any FriendFinder
```

`FriendFinderFactory.make` primește patru parametri. Toți au valori implicite, deci oricare poate lipsi din apel:

- `configuration`: o `FriendFinderConfiguration`; implicit `FriendFinderConfiguration()`. Valorile implicite sunt cele folosite la testele din secțiunea 6; nu le schimbați fără motiv. `keychainService` se alege o singură dată, înainte de prima versiune publicată: o schimbare ulterioară pierde grupurile existente. `organizerPublicKeyHex` e `nil` implicit: fără el nu se arată și nu se trimit anunțuri (pasul 15).
- `internet`: transportul pe internet, descris în secțiunea 4; implicit `nil`, adică doar Bluetooth. Fie `HTTPInternetTransport(configuration:)`, fie transportul vostru.
- `crowd`: serviciul de aglomerație, de exemplu `HTTPCrowdService(configuration:)`; implicit `nil`: `status.crowdAvailable` e `false` și fluxul `crowd` rămâne gol (pasul 14).
- `venue`: serviciul de locuri, anunțuri prin backend și statistici, de exemplu `HTTPVenueService(configuration:)`; implicit `nil`: `status.venueAvailable` e `false`, nu există locuri și nici statistici; anunțurile circulă totuși prin Bluetooth (pașii 15–17).

Până aveți un transport, chemați `FriendFinderFactory.make()` fără parametri: doar Bluetooth.

**Cu și fără backend.** Demo-ul alege în `FriendFinderDemo/Sources/App/Composition.swift`:

```swift
var configuration = FriendFinderConfiguration()
configuration.organizerPublicKeyHex = organizerPublicKeyHex()   // din Info.plist FFOrganizerPublicKey; nil dacă lipsește
guard let backend = backendConfiguration() else {
    // fără backend: relee Nostr publice, fără aglomerație, locuri sau statistici
    return FriendFinderFactory.make(
        configuration: configuration, internet: NostrInternetTransport(), crowd: nil, venue: nil
    )
}
return FriendFinderFactory.make(
    configuration: configuration,
    internet: HTTPInternetTransport(configuration: backend),
    crowd: HTTPCrowdService(configuration: backend),
    venue: HTTPVenueService(configuration: backend)
)
```

`BackendConfiguration(baseURL:apiKey:timeout:)` e din `FriendFinderHTTP`; `apiKey` și `timeout` (implicit 8 s) sunt opționale. Cheia se trimite ca antet `X-FF-Key` la fiecare cerere. Cele trei servicii primesc aceeași configurație și pot primi opțional un `URLSession` (pentru teste); implicit fiecare își face o sesiune efemeră, fără cookie-uri și fără cache.

`Composition.swift` citește din `Info.plist`:

| Cheie | Efect |
| --- | --- |
| `FFBackendURL` | Spațiile de la capete se taie. Gol, lipsă, ceva ce nu e adresă `http` sau `https` cu gazdă: nu există backend |
| `FFBackendKey` | Cheia API, opțională; goală înseamnă fără cheie |
| `FFOrganizerPublicKey` | Cheia publică Ed25519 a organizatorului. Se taie spațiile și se trece pe litere mici; trebuie să aibă exact 64 de caractere hexazecimale, altfel contează ca lipsă |

Un cod de organizator, jetonul lui și cheia privată nu stau niciodată în aplicație sau în `Info.plist`: modulul le derivă la deblocare (pasul 17).

Ce merge fără fiecare serviciu:

| Dacă lipsește | Ce se întâmplă |
| --- | --- |
| `internet` | Doar Bluetooth. `status.internetReachable` rămâne `false`. Prietenii se văd doar cât sunt în raza Bluetooth |
| `crowd` | `status.crowdAvailable == false`; fluxul `crowd` dă `CrowdSnapshot.empty`; `setCrowdSharing(_:)` memorează alegerea (`status.isCrowdSharing`), dar nu trimite nimic |
| `venue` | `status.venueAvailable == false`; `places` dă `PlacesSnapshot.empty`; `savePlace`, `deletePlace` și `venueStats` aruncă `VenueError.unavailable`; anunțurile nu se iau de la backend și nu se urcă la el, dar circulă prin Bluetooth |
| `configuration.organizerPublicKeyHex` | `status.announcementsAvailable == false`; `announcements` rămâne gol; `unlockOrganizer(code:)` dă `false`. Telefonul retransmite totuși anunțurile prin Bluetooth |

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

Modulul dă datele prin opt fluxuri `AsyncStream`: `friends`, `me`, `status`, `diagnostics`, `events`, `crowd`, `announcements` și `places`. **Fiecare acces la proprietate întoarce un flux nou**, care începe cu valoarea curentă și continuă cu schimbările. Două ecrane pot citi același flux fără să-și ia valorile unul altuia. Excepție: `events` nu are o valoare curentă și dă doar evenimentele de după abonare. Fluxurile `crowd`, `announcements` și `places` încep cu valoarea curentă, goală cât timp nu a sosit nimic.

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
| `status` | `FriendFinderStatus` | Permisiuni, Bluetooth, internet, număr de legături, pauză, grup, aglomerație, mod de organizator, ce servicii există (secțiunea 8) |
| `diagnostics` | `Diagnostics` | Detalii pentru un ecran de depanare (secțiunea 9) |
| `events` | `FriendFinderEvent` | Pinguri primite (`.pingReceived`) și anunțuri noi, complete și verificate (`.announcementReceived`) |
| `crowd` | `CrowdSnapshot` | Aglomerația din jur, pe celule de 50 m (pasul 14) |
| `announcements` | `[Announcement]` | Anunțurile organizatorului valabile acum, cele mai noi primele (pasul 15) |
| `places` | `PlacesSnapshot` | Locurile organizatorului, fiecare cu nivelul de aglomerație (pasul 16) |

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

### Pasul 10 bis · Poziția netezită (`PositionFilter`)

Un telefon care stă pe loc trimite poziții la 5 m una de alta; desenate ca atare, prietenul „sare”. `PositionFilter` (în `FriendFinderKit/Sources/FriendFinderKit/Location/PositionFilter.swift`, public) dă o poziție stabilă per persoană: filtru Kalman cu viteză constantă, cu detectarea staționării. E pur: fără ceas, fără jurnal, `Sendable`; timpul vine odată cu poziția. Modulul nu îl apelează singur. Îl hrăniți dumneavoastră, la fiecare valoare nouă din `friends` și din `me`, și desenați ce întoarce, nu `FriendState.coordinate`.

```swift
// Un filtru per persoană, ținut de aplicație (cheia: FriendID; pentru „eu”, o cheie proprie).
var filters: [FriendID: PositionFilter] = [:]

func shown(_ friend: FriendState, receivedAt: Date) -> PositionFilter.Output? {
    guard let coordinate = friend.coordinate, let fixTime = friend.updatedAt else { return nil }
    var filter = filters[friend.id] ?? PositionFilter()
    let output = filter.update(coordinate: coordinate,
                               horizontalAccuracy: friend.accuracyMeters,
                               fixTime: fixTime,        // ora poziției GPS, nu ora sosirii
                               receivedAt: receivedAt)  // ora la care a ajuns pe telefon
    filters[friend.id] = filter
    return output
}
```

Ce întoarce `Output`:

| Câmp | Sens | Ce faceți |
| --- | --- | --- |
| `coordinate` | Poziția de arătat | Desenați-o |
| `didReset` | Început nou: prima poziție a persoanei, o pauză de peste 30 s între două poziții, sau un salt confirmat de peste 20 m | Faceți o apariție în fundal (crossfade), nu o alunecare |
| `isStationary` | Persoana stă pe loc: coordonata e ținută exact, nu se mișcă | Fără animație de mișcare; puteți opri săgeata de direcție |

Reguli:

- Apelați `update` la fiecare poziție primită, în ordinea sosirii. Una **mai veche** decât ultima văzută (a venit târziu pe altă cale sau de două ori) nu schimbă nimic: se întoarce rezultatul anterior, cu `didReset` fals. Nu o filtrați dumneavoastră.
- `horizontalAccuracy` e `FriendState.accuracyMeters` (sau `SelfState.accuracyMeters`); `nil`, zero sau negativ înseamnă necunoscut și se socotește 20 m. Filtrul citește valoarea ca abatere standard pe axă, adică prudent: telefoanele raportează precizia cam optimistă. Merge bine cât precizia raportată nu e mai optimistă decât zgomotul real cu mai mult de 1,25 ori; dacă telefoanele voastre mint mai tare în sus, înmulțiți precizia înainte să o dați.
- `SelfState` (propria poziție) nu are `updatedAt`: dați ora sosirii valorii și ca `fixTime`, și ca `receivedAt`.
- `receivedAt` apără de ceasuri care merg înainte: o oră a poziției mai târzie decât ora sosirii se înlocuiește cu cea din urmă.
- La ieșirea din grup, la pauza unui prieten (`isPaused`) sau când `coordinate` devine `nil`, aruncați filtrul (`filters[id] = nil`). Altfel, prima poziție după pauză vine oricum peste 30 s și începe de la zero, dar un filtru uitat ocupă memorie.
- Doar pentru poziții din ultimele minute: filtrul nu are sens pentru `.old` (peste 600 s); arătați acelea cum le arătați acum.
- Poziția unui prieten care abia a apărut e „agitată” primele ~25 s (circa 30 m de drum în total, față de peste 300 m brut), până când filtrul își dă seama că stă pe loc; apoi nu se mai mișcă. Când începe să meargă, filtrul îl lasă după 5–9 poziții (15–27 s la 3 s între poziții) și îl urmărește de-acolo. Pentru că pornirea mersului nu se poate deosebi mai devreme de zgomotul GPS, nu promiteți mai mult în interfață.

### Pasul 11 · Ping („Vino la mine”)

Trimiterea:

```swift
Task { await finder.ping(friend.id) }
```

Trimiterea nu aruncă și nu face nimic dacă modulul nu rulează sau telefonul nu e în grup. Pachetul pleacă în trei copii, la 1,5 s una de alta, pe Bluetooth și, cu transport pe internet, pe internet; prietenul primește un singur eveniment. Pauza de partajare nu oprește un ping.

Primirea, într-un loc care trăiește cât aplicația, de exemplu lângă modul:

```swift
Task {
    for await event in finder.events {
        switch event {
        case let .pingReceived(from: _, name: name, at: _):
            scheduleLocalNotification(title: "\(name) te caută")   // codul vostru, cu UNUserNotificationCenter
        case let .announcementReceived(announcement):
            showAnnouncementBanner(announcement)                    // codul vostru, pasul 15
        }
    }
}
```

`.pingReceived` ajunge cel mult o dată pe prieten la 10 s, cu numele cunoscut până atunci (gol dacă profilul n-a sosit încă). Un ping trimis cu mai mult de 30 s înainte să ajungă e ignorat. `switch` fără `default` are nevoie de ambele cazuri; dacă păstrați `if case`, ignorați restul.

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

La deconectarea din contul Nibiru, chemați `leaveGroup()`, `stop()` și, dacă telefonul a fost deblocat ca organizator, `lockOrganizer()` (pasul 17), ca grupul și codul de organizator să nu treacă la următorul utilizator al telefonului.

### Pasul 14 · Aglomerația

Aglomerația arată câte telefoane cu aplicația sunt în fiecare celulă de 50 m din jurul utilizatorului. E singura funcție în care ceva derivat din poziție pleacă de pe telefon necriptat, deci are acord separat, oprit implicit (decizia 37).

Ce pleacă de pe telefon, doar cu acordul pornit: indicele celulei (de exemplu `"123:456"`), sub un cod aleatoriu de 32 de caractere hexazecimale, schimbat la circa 10 minute, la circa un minut. Nu pleacă nume, grup sau poziție exactă. Nu trebuie să fie nimeni într-un grup. Nu se trimite nimic cât timp locația e refuzată, nici cu acordul pornit.

```swift
finder.setCrowdSharing(true)    // acord dat; se păstrează între lansări
finder.setCrowdSharing(false)   // acord retras
```

`setCrowdSharing(_:)` e independent de `setSharing(_:until:)`: pauza cu prietenii nu oprește raportările de aglomerație, iar oprirea aglomerației nu pune prietenii în pauză. Alegerea curentă e în `status.isCrowdSharing`.

Retragerea acordului oprește raportările, nu și numărătoarea: cu `crowd` dat în `make`, numerele pentru fluxul `crowd` se cer la circa 30 s, pentru celula în care e telefonul, cât timp modulul rulează și locația e permisă, indiferent de acord. Backend-ul vede atunci celula (fără cod, cu adresa IP). Spuneți asta în ecranul de acord.

Citirea:

```swift
Task {
    for await snapshot in finder.crowd {
        for state in snapshot.cells {                          // cei mai aglomerați primii
            drawCell(state.cell.corners, level: state.level)   // codul vostru: un poligon cu 4 colțuri
        }
    }
}
```

| Tip | Câmpuri |
| --- | --- |
| `CrowdSnapshot` | `cells: [CrowdCellState]`, `total: Int` (telefoane numărate în zonă), `updatedAt: Date?`; `CrowdSnapshot.empty` |
| `CrowdCellState` | `cell: CrowdCell`, `count: Int`, `share: Double` (0...1, din totalul zonei), `level: CrowdLevel` |
| `CrowdCell` | `row`, `col`, `id` (`"row:col"`), `center: Coordinate`, `corners: [Coordinate]` (sud-vest, sud-est, nord-est, nord-vest), `CrowdCell.containing(_:)` |
| `CrowdLevel` | `.quiet`, `.moderate`, `.busy`, `.packed`, în ordine crescătoare |

Nivelul vine din ponderea celulei în totalul zonei: 25% sau mai mult e `.packed`, 12% `.busy`, 5% `.moderate`, sub asta `.quiet`; o celulă cu mai puțin de 2 telefoane e mereu `.quiet`. Nu recalculați nivelul; folosiți `CrowdLevel`.

`status.crowdAvailable` spune dacă s-a dat un `CrowdService`. Fără el, fluxul `crowd` dă mereu `CrowdSnapshot.empty`: ascundeți stratul și acordul. `status.nearbyPhoneCount` e o estimare locală, fără server, a câte alte telefoane cu aplicația au fost auzite prin Bluetooth în ultimele 60 s, din orice grup sau fără grup.

Se numără doar telefoanele cu semnal care au acceptat raportarea. Un loc fără semnal poate apărea gol, deși e plin (vezi secțiunea 7).

### Pasul 15 · Anunțurile organizatorului

Un anunț e un text scurt (programul s-a schimbat, avertizare meteo) care ajunge la toate telefoanele cu aplicația, din telefon în telefon prin Bluetooth și prin backend. Fiecare anunț e semnat cu cheia organizatorului (Ed25519) și verificat de fiecare telefon (decizia 41).

Dați modulului cheia publică a organizatorului, 64 de caractere hexazecimale, în configurare:

```swift
var configuration = FriendFinderConfiguration()
configuration.organizerPublicKeyHex = "<64 de caractere hexazecimale>"   // din Info.plist, cum face Composition.swift
let finder = FriendFinderFactory.make(configuration: configuration, internet: transport, crowd: crowd, venue: venue)
```

O valoare care nu e cheie validă contează ca `nil`. Fără cheie nu se arată și nu se trimit anunțuri (`status.announcementsAvailable == false`).

```swift
Task {
    for await list in finder.announcements {   // valabile acum, cele mai noi primele
        current = list                         // codul vostru
    }
}
```

`announcements` dă doar anunțuri complete, cu semnătura verificată; un anunț expirat iese din listă. `FriendFinderEvent.announcementReceived(Announcement)` ajunge o singură dată pe anunț, când devine complet și verificat pe acest telefon (pentru banner și notificare locală); nu ajunge pentru un anunț trimis de acest telefon, dar acela apare în `announcements`.

| Tip | Câmpuri |
| --- | --- |
| `Announcement` | `id: UInt64`, `kind: AnnouncementKind`, `text: String` (cel mult 304 de octeți UTF-8), `issuedAt: Date`, `expiresAt: Date`, `idHex: String`, `isValid(at:) -> Bool` |
| `AnnouncementKind` | `.information`, `.scheduleChange`, `.weather`, `.urgent` |

Pentru o notificare locală, păstrați `idHex` ca să nu notificați de două ori același anunț; demo-ul face asta în `FriendFinderDemo/Sources/App/AnnouncementCenter.swift`.

**Oferte.** O ofertă („2 la 1 la standul X în următoarele 15 minute”, sau „4 beri pentru grupul tău, a patra e gratis”) nu cere nimic în plus de la aplicația gazdă: e un anunț semnat al cărui text începe cu o linie `@o1` (`docs/WIRE_FORMAT.md`, secțiunea 20; decizia 112), deci vine tot prin `announcements`. Pachetul oferă `Offer.parse(_ announcement:)`, `Offer.valid(in:at:)` (ofertele valabile acum, cele mai noi primele), `Offer.machineLine(_:)` și `Offer.announcementText(_:humanText:)` pentru scriere, și `HourlyCap` (cel mult N folosiri pe oră). Un anunț care nu e ofertă valabilă rămâne anunț obișnuit; gazda care nu face nimic îl arată întreg, cu linia. Dacă vreți oferte, scoateți-le din lista de anunțuri (`Offer.parse($0) == nil`), ca să nu apară de două ori, și nu le dați banner sau notificare ca anunțurilor. Demo-ul face asta în `AnnouncementCenter.swift` și desenează secțiunea Oferte în `Components/OfferViews.swift`. Regula de apropiere (150 m de un loc din datele sălii, poziția rămâne pe telefon), plafonul de 3 notificări pe oră pe telefon și contoarele locale „afișată” și „deschisă” sunt ale aplicației, nu ale pachetului (decizia 113). Contoarele nu pleacă nicăieri. Organizatorul trimite cel mult 4 oferte pe oră dintr-un telefon, în compunere (`Organizer/OrganizerOffer.swift`). Nu e verificat pe telefoane: ramura a fost compilată și testată doar în pachet și în compilarea aplicației; vezi „Testul Oferte” din `docs/TESTS_DEVICE.md`.

### Pasul 16 · Locurile

Un loc e un punct al incintei (restaurant, bar, scenă, intrare, toalete, punct medical), definit de organizator, cu nivelul lui de aglomerație. Locurile vin de la backend prin `VenueService`; nu se caută nimic la terți.

```swift
Task {
    for await snapshot in finder.places {   // cele mai aglomerate primele
        for place in snapshot.places {
            showPlace(place.name, place.category, place.level)   // codul vostru
        }
    }
}
```

| Tip | Câmpuri |
| --- | --- |
| `PlacesSnapshot` | `places: [Place]`, `total: Int` (telefoane active în incintă), `updatedAt: Date?`; `PlacesSnapshot.empty` |
| `Place` | `id` (16 caractere hexazecimale mici), `name`, `category: PlaceCategory`, `coordinate`, `radiusMeters`, `count`, `share`, `level: CrowdLevel` |
| `PlaceCategory` | `.restaurant`, `.bar`, `.stage`, `.entrance`, `.toilets`, `.medical`, `.other` (și orice categorie necunoscută de la server) |

Fluxul `places` dă `PlacesSnapshot.empty` până la prima citire reușită și mereu fără `VenueService` (`status.venueAvailable == false`). Nivelul se decide ca pentru celule.

### Pasul 17 · Modul de organizator

Modul de organizator se deblochează cu codul organizatorului, un text lung. Din el modulul derivă cheia de semnare și jetonul pentru backend (decizia 42). Codul nu se scrie în jurnale și nu pleacă nicăieri; nu-l puneți în aplicație, în `Info.plist` sau în depozit.

```swift
if finder.unlockOrganizer(code: typedCode) {   // true doar dacă ține cheia publică din configurare
    // status.isOrganizer == true; se păstrează între lansări
} else {
    showError("Cod greșit.")                    // codul vostru; mereu false fără cheie configurată
}
finder.lockOrganizer()                          // iese din modul și uită codul de pe telefon
```

Apelurile de organizator, cu erorile lor:

| Apel | Ce face | Aruncă |
| --- | --- | --- |
| `sendAnnouncement(text:kind:validMinutes:) async throws -> Announcement` | Semnează și trimite un anunț, prin Bluetooth și, cu `VenueService`, prin backend. `text`: fără spațiile de la capete, cel mult 304 de octeți UTF-8. `validMinutes`: 1...1440 | `AnnouncementError.notOrganizer` (modul blocat), `.emptyText`, `.textTooLong`, `.invalidDuration`. Nu aruncă dacă urcarea la backend eșuează: modulul reîncearcă singur câteva minute |
| `savePlace(_ draft: PlaceDraft, id: String?) async throws -> String` | Creează (`id == nil`) sau înlocuiește un loc; întoarce id-ul. Cere backend | `VenueError.notOrganizer`, `.invalidPlace`, `.unavailable` |
| `deletePlace(id: String) async throws` | Șterge un loc. Cere backend | `VenueError.notOrganizer`, `.unavailable` |
| `venueStats() async throws -> VenueStats` | Totaluri anonime. Cere backend | `VenueError.notOrganizer`, `.unavailable` |

`VenueError`: `.notOrganizer` când modul e blocat sau backend-ul refuză jetonul (HTTP 403); `.invalidPlace` când `PlaceDraft.validated()` refuză ciorna (numele tăiat de spații are 1...60 de caractere, raza 10...500 m, coordonata e validă) sau backend-ul o refuză (HTTP 400); `.unavailable` fără `VenueService`, fără rețea sau la orice alt răspuns al serverului. Ordinea verificărilor la `savePlace`: `.notOrganizer`, `.invalidPlace`, `.unavailable`.

```swift
let id = try await finder.savePlace(
    PlaceDraft(name: "Scena mare", category: .stage,
               coordinate: Coordinate(latitude: 44.4268, longitude: 26.1025), radiusMeters: 80),
    id: nil
)
let announcement = try await finder.sendAnnouncement(
    text: "Scena se deschide la 20:00", kind: .scheduleChange, validMinutes: 120
)
let stats = try await finder.venueStats()
```

`VenueStats`: `activeTokens`, `occupiedCells`, `activeGroups`, `storedPackets`, `places`, `announcements`, `history: [VenueStats.Sample]` (câte un eșantion pe minut, ultimele 60, cele vechi primele; `Sample` are `time` și `activeTokens`), `fetchedAt`. Sunt numere: organizatorul nu vede persoane, nici poziții, nici grupuri anume. Pozițiile prietenilor sunt criptate pe grup și nu ajung la organizator sau la server.

### Pasul 18 · Ecranele FindMe ca modul în aplicația gazdă

Demo-ul e acum un înveliș care imită aplicația Nibiru, iar FindMe e **o filă** a lui (decizia 95). Singurul punct de intrare e `FriendFinderDemo/Sources/Shell/FindMeRootView.swift`; comentariul de la începutul fișierului e scris pentru inginerii Nibiru și e sursa adevărului, aici e doar rezumatul.

```swift
// Creat O SINGURĂ DATĂ, la lansare (AppDelegate), nu într-un view.
let configuration = FindMeConfiguration(
    model: model,                       // AppModel: motorul și starea tuturor ecranelor
    hostName: "Nibiru",
    onExit: { tab = .home },            // ce face banda „‹ Nibiru”; nil o ascunde
    onNeedsFront: { tab = .findMe }     // un tap pe o notificare FindMe cere ecranul
)

TabView(selection: $tab) {
    // ... filele Nibiru ...
    FindMeRootView(configuration: configuration, isVisible: tab == .findMe)
        .toolbar(tab == .findMe ? .hidden : .automatic, for: .tabBar)
        .tabItem { Label("FindMe", systemImage: "mappin.and.ellipse") }
        .tag(Tab.findMe)
}
.onAppear { configuration.installHostHooks() }   // o dată, la rădăcina gazdei
```

- **Ce primește:** `FindMeConfiguration(model:)`; restul e opțional. **Ce deține FindMe:** cele patru file ale lui și bara lor, introducerea numelui, permisiunile, gruparea, toate sheet-urile și acoperirile, bannerele, motorul și notificările lui. Gazda nu desenează nimic din ele.
- **O singură bară de file odată:** gazda își ascunde bara cât FindMe e în față (rândul cu `.toolbar`), iar drumul înapoi e banda subțire de sus. Dacă gazda are propriul drum înapoi, `onExit: nil` ascunde banda.
- **`isVisible` trebuie să fie adevărat doar când fila FindMe e în față.** Când devine fals, FindMe își închide sheet-urile, iar un anunț primit își arată bannerul de sistem (bannerul din aplicație nu se vede). Selecția, fila, busola, camera hărții și motorul nu se pierd.
- **Gazda poate citi** `unreadAnnouncements`, `friendsInGroup` și `isInGroup` (pentru un ecuson sau o frază pe pagina de start) și poate folosi `FindMeLineupView(configuration:)`, programul cu schimbările semnate ale organizatorului, fără rețea, în propriul ecran de line-up.
- **Linie de logică atinsă în ecranele FindMe:** `AppModel.isHostShowingFindMe` (implicit `true`), ascultat de `isAnnouncementBannerInFront`. Nimic altceva din ecranele existente nu s-a schimbat pentru înveliș.
- **Lucruri de înlocuit de Nibiru:** `ShellMock.swift` (bilet, card, știri: date inventate), `ShellPalette.swift` (culorile; `BrandTheme` le preia), locurile `ShellSlot` (siglă și fotografii, după nume, în catalogul de resurse) și `Wrapped/FestivalDiary.swift` (`FestivalDiarySource`: aplicația reală îl umple dintr-un depozit local, demo-ul din `MockDiarySource`).
- **Nibiru Wrapped (decizii 97, 108 și 109):** povestea festivalului persoanei, cinci ecrane animate calculate pe telefon, deschisă din pagina de start a gazdei: nopțile, muzica (seturi și drop-uri), „Tu și gașca ta”, harta „Pe unde ai fost” (planul sălii din `halo-events.json`, cu locurile vizitate numerotate și unite în ordinea vizitei) și presale pentru sezonul următor. Fiecare ecran se distribuie ca imagine 1080 × 1920 cu o bandă de marcă (numele festivalului și hashtagul gazdei, plus semnul „Find Me, Please!”) și cu o legendă text care conține hashtagul; foaia de distribuire e a sistemului, nu povestea directă Instagram (ar cere un ID de aplicație Facebook). Gazda dă `festivalName` (implicit „NIBIRU”), `shareHashtag` (implicit „#NIBIRU”; `use(.beachPlease)` pune „Beach, Please!” și „#BeachPlease”) și `presaleURL` în `FindMeConfiguration`; fără `presaleURL`, butonul ultimului ecran deschide o foaie de demonstrație. Jurnalul vine din `DiaryStore` (`festival-diary.json` în folderul aplicației, citit, nescris de nimic încă); când e gol, ecranele folosesc jurnalul demonstrativ și poartă eticheta „Date demonstrative”. Mediile festivalului sunt demonstrative până când organizatorul le publică.

**PROPUNERE (nu se face acum): ecranele FindMe într-un pachet `FriendFinderUI`.** Azi ecranele stau în ținta aplicației demo (`FriendFinderDemo/Sources/`), iar o aplicație gazdă le-ar copia. Propunem un al doilea pachet local, lângă `FriendFinderKit`, cu `FriendFinderKit` ca singură dependență: `FriendFinderUI` ar conține `AppModel`, ecranele (`Screens/`, `Tabs/`, `Components/`, `Features/`, `Venue/`, `Organizer/`), `Strings` și resursele (planul sălii), și ar face publice exact cele trei tipuri de mai sus (`FindMeConfiguration`, `FindMeRootView`, `FindMeLineupView`) plus `AppModel.init(finder:)`. Demo-ul ar rămâne doar `Shell/`, `AppDelegate` și `Composition`. De ce nu acum: mutarea atinge aproape fiecare fișier pe care alte ramuri îl editează în paralel (restilizarea ecranelor, harta, busola), deci ar produce conflicte la fiecare unire; resursele (`halo-events.json`, catalogul de imagini) trebuie mutate în `Bundle.module`; iar `Info.plist`, modurile de fundal și extensia pentru Dynamic Island rămân oricum la aplicația gazdă. Ordinea sigură: întâi se unesc ramurile de ecrane, apoi o singură mutare cu `git mv`, apoi `public` pe cele trei tipuri.
**Trafic și Raport sponsor (demo, deciziile 110 și 111).** Pagina „Harta live” a organizatorului (`Organizer/CrowdMap/CrowdMapScreen.swift`) are un control segmentat cu trei pagini: „Hartă”, „Trafic” și „Raport sponsor” (fișierele noi sunt în `Organizer/Traffic/`). „Trafic” e o listă a locurilor (hale sau zone, plus baruri, toalete și intrare), cu oameni acum, cât de plin e, tendința pe 30 de minute, coada estimată și vizitele de azi, și un banner când un loc trece de 90 % din capacitate. „Raport sponsor” e raportul unui „Sponsor demo” pentru o zonă aleasă, cu o imagine lungă de partajat (`ImageRenderer`). Ambele sunt **date demonstrative**, scrise pe ecran: numerele vin din același câmp simulat ca harta (`CrowdTraffic`, construit din `CrowdField`, același minut simulat), cozile și vizitele sunt un model, iar cifrele raportului sunt exemplul dat de proprietar. Nu există motor, fir de transmisie sau backend nou: cât timp nu există raportarea reală din telefoane, aceste pagini nu trebuie prezentate ca măsurători. Un loc sub 10 oameni arată „sub 10”. Argumente de lansare DEBUG (cu `-FFDemoData YES -FFDemoOrgMap crowd`): `-FFDemoOrgSection traffic|sponsor`, `-FFDemoOrgScroll end`, `-FFDemoOrgReportImage YES` (scrie imaginea de partajare în Documents).

**Aspectul NIBIRU al paginilor organizatorului.** Harta, „Trafic” și „Raport sponsor” sunt mereu întunecate (fără trecere pe tema deschisă a sistemului), cu aceleași culori: fond negru, text alb, carduri #111 și #1A1A1A cu linii #303030, un singur accent roz (#FFA0D1 cu text negru pe butonul principal și pe segmentul ales; #FF93D9 pentru linii subțiri), culori semantice stinse și mereu însoțite de un cuvânt (`Organizer/NibiruTheme.swift`). Harta desenează mulțimea ca praf fin (puncte de 1,4 până la 2,2 pt, transparente, cel mult ~28.000 în aglomerație): luminozitatea arată densitatea (gri-albăstrui spre gri deschis, cu o lumină moale în spatele celulelor pline; chihlimbar doar pentru cele mai pline 5 % dintre puncte), iar numărul de oameni pe zonă stă mic lângă nume. Valul căutării (80 ms pe pas) desenează doar punctele care au primit cererea (`CrowdWaveLayer`); praful static e un strat separat, care nu se redesenează la un pas al valului; cu „Reduce Motion” se vede direct sfârșitul. Pagina scrie „SIMULARE” lângă titlu și „amplasare aproximativă, nu planul oficial”; locația se numește „HALO · simulare”. Raportul sponsor se deschide pe standul cu cifrele exemplu (64.000 au trecut, 18.500 s-au oprit, 6 minute, vârf 21:00–23:00, 9.200 cupoane). Rețeaua pornește implicit la 40 % cu aplicația și 40 m pe terenul festivalului (25 % și 25 m în HALO), cu „Tu” spre mijloc și prietenul la marginea Scenei 2: cererea ajunge pe 4 salturi la cam 70 % din telefoane (albastru #4A86E8), iar spațiul aerisit dintre zone are o parte mică de oameni (`CrowdField.ambientShare`). Nu s-a văzut pe telefon sau în simulator: imaginile s-au făcut pe macOS cu `ImageRenderer`, fără controalele sistemului (cursoarele și meniul apar ca simboluri de lipsă).

### Reguli pe care aplicația gazdă trebuie să le păstreze

Ele vin din `docs/DECISIONS.md` și din felul în care e scris pachetul.

1. **Nicio poziție în clar nu pleacă de pe telefon.** Singura excepție e indicele celulei de 50 m, sub un cod aleatoriu, cu acordul separat al utilizatorului (decizia 37). Aplicația nu trimite poziția nicăieri.
2. **Aplicația nu importă `CoreLocation`, `CoreBluetooth` sau `CryptoKit`.** Poziția proprie vine din fluxul `me` și se desenează ca marcaj obișnuit, nu cu punctul albastru al MapKit (decizia 36). Demo-ul importă `MapKit` doar pentru hartă.
3. **Fără `MKDirections`, geocodare sau căutare.** Spre prietenul ales se desenează o linie dreaptă; un traseu ar trimite la Apple poziția ta și a prietenului. Locurile vin de la organizator, nu dintr-un serviciu de hărți (decizia 40).
4. **Un anunț se arată doar dacă vine din `announcements` sau din `FriendFinderEvent.announcementReceived`.** Pachetul verifică semnătura; aplicația nu arată ca anunț text din nicio altă sursă: nici o notificare push proprie, nici un răspuns de server citit direct, nici textul unui alt prieten. Fără semnătură, oricine ar putea trimite o alarmă falsă.
5. **Organizatorul vede numere, nu persoane.** Ecranele de organizator arată totaluri, celule și locuri; nu cereți și nu desenați poziția unui participant.
6. **Codul de organizator nu stă în aplicație.** Se scrie de organizator, la deblocare. Cheia publică e configurare, nu secret.
7. **Cheia API și adresa backend-ului** pot sta în `Info.plist`, dar nu le scrieți în jurnale sau în depozit.

### Tema festivalului la lansare (demo)

Aceeași aplicație se arată în două teme, la alegere, la pornire: `-FFTheme nibiru` (implicit), `-FFTheme beachplease` (negru cu verdele neon al festivalului, nume „BEACH, PLEASE!” și „#BeachPlease”) sau `-FFTheme standard`. Se citește o singură dată; nu există comutare în timpul rulării (decizia 120). Culorile sunt în `Theme/BrandTheme.swift`, numele și hashtagul în `BrandTheme.festival`. Din Xcode: *Edit Scheme > Run > Arguments*, sau `xcrun simctl launch <id> <bundle> -FFTheme beachplease`.

## 4. Internetul și backend-ul

Modulul nu știe nimic despre un server anume. Vorbește cu exteriorul prin trei protocoale pe care le dă aplicația gazdă: `InternetTransport` (pachetele criptate), `CrowdService` (aglomerația) și `VenueService` (locuri, anunțuri prin backend, statistici). Fiecare e opțional și intră în `FriendFinderFactory.make` (pasul 4).

Două căi:

- **Backend-ul din `backend/`.** Produsul `FriendFinderHTTP` are implementările gata: `HTTPInternetTransport`, `HTTPCrowdService` și `HTTPVenueService`, toate cu `init(configuration: BackendConfiguration, session: URLSession? = nil)`. Rutele, variabilele de mediu și rularea sunt în `backend/README.md`; formatele pe octeți, în `docs/WIRE_FORMAT.md`. Cu aceste trei servicii, nu mai scrieți nimic în această secțiune.
- **Serverul vostru.** Scrieți `InternetTransport` (exemplul de mai jos). Pentru aglomerație, locuri, anunțuri prin backend și statistici trebuie să implementați `CrowdService` și `VenueService` după rutele din `backend/README.md`, sau să le lăsați `nil` și să renunțați la ele (pasul 4, tabelul „Ce merge fără fiecare serviciu”).

Protocolul pachetelor:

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
| Ce întoarce | Pachetele aceluiași `GroupTag` primite la sau după `since`, cele mai vechi primele. Un server poate scădea o marjă (de exemplu 30 s) din `since` înainte de comparație, pentru diferența dintre ceasul telefonului și al serverului; duplicatele rezultate nu strică. Backend-ul din `backend/` nu scade nimic și întoarce cel mult 500 de pachete, cele mai recente; `HTTPInternetTransport` trimite `since` neschimbat |
| Mărime | 76–103 octeți per pachet. Respingeți ce trece de 256 de octeți |
| Răspuns | Modulul se uită la cel mult 1.000 de pachete dintr-un răspuns și aruncă pachetele mai vechi de 10 minute |
| Duplicate | Același pachet poate veni de mai multe ori, de la telefoane diferite. Serverul le poate păstra pe toate sau le poate elimina. Backend-ul din `backend/` le elimină: două pachete sunt la fel când octeții lor diferă cel mult în bitul 0 al primului octet, iar copia cu bitul șters (urcată de expeditor) o înlocuiește pe cea cu bitul pus (urcată de o punte), nu invers (DECISIONS 73; `backend/README.md`, „Packets are stored once”) |

Serverul **nu are voie**:

- să modifice octeții unui pachet;
- să păstreze pachete peste 10 minute sau să țină un istoric al lor;
- să lege în jurnale un `GroupTag` de un cont sau de o adresă IP mai mult decât cere limitarea traficului;
- să refuze un pachet fiindcă cel care îl urcă nu e membru al grupului. O punte urcă pachetele oricărui grup auzit prin Bluetooth, iar serverul nu are cum să afle membrii.

### Volum per telefon

| Operație | Ritm |
| --- | --- |
| `publish`, poziția proprie | la 9 s (prima trimitere Bluetooth la cel puțin 7 s după cea anterioară) și la o deplasare de peste 20 m |
| `publish`, profilul (numele) | la 60 s |
| `fetch` | la 5 s, cât aplicația rulează și e într-un grup |
| `publish` ca punte | cel mult 5 pe secundă (rafală de 20), 2 pe secundă pentru un `GroupTag` (rafală de 6), o poziție pe membru la cel puțin 10 s, deci la 12–13 s cu ritmul Bluetooth |

Un telefon care stă pe loc publică astfel circa 7,7 pachete pe minut: 6,7 poziții și un profil. Cu citirile, cu aglomerația și cu locurile, face cel mult circa 26 de cereri pe minut (0,43 pe secundă). Un server care ține 500 de pachete pe `GroupTag`, ca cel din `backend/`, păstrează toate cele 10 minute doar pentru grupuri de cel mult 6 membri, fără copiile urcate de punți; la grupuri mai mari pleacă mai devreme cele mai vechi pachete, iar profilurile rămân printre cele mai noi 500 până la circa 65 de membri (decizia 54). Prima cerere `fetch` după pornire cere ultimele 10 minute. Modulul ține cel mult 4 publicări proprii și 20 de publicări de punte în desfășurare simultan; ce depășește se aruncă. Pentru serverul vostru, asta înseamnă cereri mici și dese, nu volum de date.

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

### Serviciile din `FriendFinderHTTP`

```swift
public struct BackendConfiguration: Sendable {
    public var baseURL: URL          // la ea se adaugă fiecare cale: /healthz, /v1/...
    public var apiKey: String?       // trimisă ca antet X-FF-Key la fiecare cerere, dacă nu e goală
    public var timeout: TimeInterval // secunde pe cerere; implicit 8
    public init(baseURL: URL, apiKey: String? = nil, timeout: TimeInterval = 8)
}
```

| Clasă | Protocol | Rute (`backend/README.md`) |
| --- | --- | --- |
| `HTTPInternetTransport` | `InternetTransport` | `POST /v1/groups/{tag}/packets`, `GET /v1/groups/{tag}/packets?since=<ms>` |
| `HTTPCrowdService` | `CrowdService` | `POST /v1/crowd/reports`, `GET /v1/crowd/cells?row=&col=&radius=` |
| `HTTPVenueService` | `VenueService` | `GET /v1/places`, `PUT` și `DELETE /v1/places/{id}`, `GET` și `POST /v1/announcements`, `GET /v1/stats` |

Rutele de organizator (`PUT` și `DELETE` pe locuri, `GET /v1/stats`) poartă jetonul în antetul `X-FF-Organizer`; nicio altă rută nu-l poartă. Jetonul îl dă modulul, din codul de organizator; aplicația nu-l vede. Serviciile nu reîncearcă și nu scriu nimic în jurnal.

Erorile lor sunt `BackendError`: `.http(status:)` (alt răspuns decât 2xx și 429), `.rateLimited(retryAfter:)` (429, cu `Retry-After` în secunde când există), `.malformed` (cerere sau răspuns care nu se potrivește API-ului, de exemplu un pachet de peste 256 de octeți; se aruncă înainte de trimitere) și `.transport` (fără răspuns: offline, depășire de timp, eroare TLS). Nu poartă adrese, etichete, celule sau jetoane. Modulul le transformă: `FriendFinder.savePlace`, `deletePlace` și `venueStats` aruncă `VenueError`, nu `BackendError` (403 devine `.notOrganizer`, 400 `.invalidPlace`, orice altceva `.unavailable`, inclusiv 503, adică funcțiile de locuri sunt oprite pe server).

Dacă scrieți voi `CrowdService` sau `VenueService`, aruncați erori care respectă `VenueErrorConvertible` (`var venueError: VenueError { get }`) ca modulul să știe ce a mers prost; orice altă eroare ajunge `VenueError.unavailable`. Protocoalele, copiate din cod:

```swift
public protocol CrowdService: Sendable {
    func report(_ reports: [CrowdReport]) async throws
    func counts(around cell: CrowdCell, radius: Int) async throws -> CrowdCounts
}

public protocol VenueService: Sendable {
    func places() async throws -> (total: Int, places: [RawPlace])
    func savePlace(id: String, draft: PlaceDraft, cells: [CrowdCell], organizerToken: String) async throws
    func deletePlace(id: String, organizerToken: String) async throws
    func announcements() async throws -> [[Data]]
    func publishAnnouncement(parts: [Data]) async throws
    func stats(organizerToken: String) async throws -> VenueStats
}
```

`announcements()` întoarce, pentru fiecare anunț valabil, părțile lui semnate, ca octeți, în ordinea indicelui; modulul le verifică, serviciul nu. Ce spune serverul despre un anunț nu se arată niciodată fără verificarea modulului.

Cu backend-ul din `backend/`, aplicația trebuie să ajungă la adresa lui prin HTTPS. iOS refuză HTTP către o adresă publică; HTTP merge doar spre rețeaua locală, cu excepția din `Info.plist` a demo-ului (pasul 2).

## 5. Permisiuni și App Store

### Ce îi spuneți utilizatorului înainte de fiecare cerere

iOS arată o singură dată fiecare cerere de permisiune. Un refuz se poate repara doar din Settings. Puneți un ecran al vostru înainte de primul `start()`, cu câte o propoziție pentru fiecare cerere care urmează:

| Cerere | Când apare | Ce explicați |
| --- | --- | --- |
| Bluetooth | la primul `start()` | Telefoanele din grup își trimit poziția direct, unul altuia, și fără semnal |
| Locație „While Using” | la primul `start()` | Prietenii văd unde ești, iar tu vezi săgeata spre ei |
| Locație „Always” | imediat după ce utilizatorul acceptă „While Using” | Prietenii te găsesc și când telefonul e blocat în buzunar |
| Camera | când deschideți scanerul de QR | Scanarea codului de grup |
| Notificări | când decideți voi | Afli când un prieten te caută și când organizatorul trimite un anunț |
| Aglomerație (acord în aplicație, nu cerere iOS) | când utilizatorul pornește comutatorul | Ce pleacă din telefon: doar celula de 50 m în care ești, sub un cod aleatoriu schimbat la 10 minute; fără nume, grup sau poziție exactă. E separat de partajarea cu prietenii și poate fi oprit oricând |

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
| Celula de 50 m în care ești și un cod aleatoriu de 32 de caractere hexazecimale | În clar, către backend, doar cu acordul pentru aglomerație pornit; codul se schimbă la circa 10 minute. Cu acordul oprit, backend-ul primește totuși celula pentru numărătoare, fără cod, la circa 30 s, cât modulul rulează |

Celula de aglomerație e o poziție aproximativă, necriptată; cum o încadrați la etichetele Apple decide responsabilul de confidențialitate, separat de poziția prietenilor. Pozițiile și numele ajung pe server, dar criptate cu o cheie pe care serverul nu o are. Nu e sigur că Apple le consideră date „colectate” în App Store Connect; decizia aparține responsabilului de confidențialitate al aplicației. Varianta prudentă: **Precise Location** și **Name**, folosite pentru **App Functionality**.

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
- Testele unitare ale pachetului trec pe macOS: 762 (693 pentru `FriendFinderKit`, 36 pentru biblioteca Nostr, 33 pentru `FriendFinderHTTP`), rulate cu `scripts/test.sh`. Cele 65 de teste ale backend-ului trec cu `npm test`. Aceste teste nu au rulat pe telefon.
- Un test pe cele patru relee Nostr publice, rulat de pe Mac, a acceptat și a întors pachete în 0,2–1,1 s; `relay.damus.io` a pierdut câte o conexiune la fiecare rulare.

### Verificat doar prin build și teste automate, nevăzut pe telefon

Intră aici tot ce s-a adăugat după probele de mai sus: aglomerația (grila, raportorul, acordul, clientul HTTP), locurile, anunțurile semnate (codare, verificare, răspândire prin Bluetooth și prin backend, semnături verificate încrucișat Swift și Node), modul de organizator, ecranele de utilizator și de organizator din demo și alegerea backend-ului în `Composition.swift`. Codul compilează pentru iOS și testele lui trec; nimic din asta nu a fost văzut funcționând pe un telefon.

Backend-ul găzduit a fost încercat doar de pe Mac: `curl` și două noduri `ffnode` fără Bluetooth, cu `--backend` și `--crowd-share`. Aplicația de pe telefon nu a vorbit cu el. Detaliile sunt în `docs/NEXT_STEPS.md`.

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
- harta, aglomerația, locurile, anunțurile și modul de organizator, pe telefoane;
- un anunț care ajunge la un telefon aflat la două salturi de organizator;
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
- **Aglomerația numără doar telefoanele cu semnal care au acceptat raportarea.** Un loc fără semnal poate apărea gol, deși e cel mai plin. Raportarea prin Bluetooth nu există (vezi `docs/LATER.md`).
- **Rapoartele de aglomerație sunt anonime, deci pot fi inventate.** Backend-ul limitează doar ritmul per adresă.
- **Backend-ul vede adresa IP** și, timp de 10 minute, șirul de celule al unui cod de aglomerație. Nu vede nume, grupuri sau poziții exacte.
- **Codul de organizator dă drept de semnare.** Cine îl află poate trimite anunțuri și poate schimba locurile până când cheia publică din aplicație și cea din backend sunt schimbate.
- **Anunțurile nu sunt criptate**, doar semnate: oricine le poate citi. Un telefon fără cheia organizatorului sau cu alta nu le arată, dar le retransmite.
- **Un anunț trece prin Bluetooth sau prin backend, nu prin pachetele de grup.** Un telefon fără semnal și fără Bluetooth spre un telefon care îl are nu-l primește.

## 8. Referința interfeței publice

Toată interfața publică stă în `FriendFinderKit/Sources/FriendFinderKit/API/`, plus `GroupInvite.qrPayload` și `GroupInvite(qrPayload:)` în `FriendFinderKit/Sources/FriendFinderKit/Crypto/GroupInvite+QR.swift`. Comentariile din aceste fișiere sunt documentația de detaliu.

### `FriendFinder` (protocol)

`public protocol FriendFinder: AnyObject, Sendable`. Semnăturile sunt cele din `API/FriendFinder.swift`.

| Membru | Ce face |
| --- | --- |
| `start() async throws` | Cere permisiunile și pornește transporturile. Aruncă `FriendFinderError`: `.locationUnauthorized` și `.bluetoothUnauthorized`, doar când refuzul e deja cunoscut și modulul nu rulează |
| `stop()` | Oprește transporturile și locația; modulul nu se mai reia singur la relansare |
| `createGroup() -> GroupInvite` | Părăsește grupul curent și creează unul nou |
| `join(_ invite: GroupInvite) throws` | Intră în grupul invitației, părăsind grupul curent. Aruncă `FriendFinderError.invalidInvite` |
| `leaveGroup()` | Părăsește grupul; nu face nimic fără grup |
| `currentInvite() -> GroupInvite?` | Invitația grupului curent, pentru reafișarea codului QR; `nil` fără grup |
| `setDisplayName(_ name: String)` | Numele văzut de ceilalți |
| `friends: AsyncStream<[FriendState]>` | Membrii și ultima lor stare |
| `me: AsyncStream<SelfState>` | Poziția și orientarea proprii |
| `events: AsyncStream<FriendFinderEvent>` | Evenimente unice, fără valoare curentă: ping primit, anunț primit |
| `status: AsyncStream<FriendFinderStatus>` | Permisiuni, conectivitate, grup, aglomerație, mod de organizator |
| `diagnostics: AsyncStream<Diagnostics>` | Detalii tehnice |
| `ping(_ friend: FriendID) async` | Trimite un ping unui membru: trei copii la 1,5 s, pe Bluetooth și, cu transport, pe internet. Nu face nimic dacă modulul nu rulează sau nu e grup |
| `setSharing(_ on: Bool, until: Date?)` | Pauză sau partajare, cu oră de schimbare opțională. Nu atinge raportarea de aglomerație |
| `crowd: AsyncStream<CrowdSnapshot>` | Aglomerația din jur, pe celule de 50 m; `CrowdSnapshot.empty` fără `CrowdService` sau cât modulul e oprit. Se reîmprospătează la circa 30 s cât modulul rulează și are poziție |
| `setCrowdSharing(_ on: Bool)` | Acordul pentru raportarea celulei proprii; oprit implicit, păstrat între lansări, separat de `setSharing`. Fără `CrowdService` alegerea se păstrează, dar nu se trimite nimic |
| `announcements: AsyncStream<[Announcement]>` | Anunțurile valabile acum, complete și cu semnătura verificată, cele mai noi primele. Gol fără cheie publică de organizator |
| `places: AsyncStream<PlacesSnapshot>` | Locurile cu nivelul de aglomerație; `PlacesSnapshot.empty` până la prima citire reușită și mereu fără `VenueService` |
| `unlockOrganizer(code: String) -> Bool` | Deblochează modul de organizator; `true` doar dacă cheia publică derivată din cod e `organizerPublicKeyHex`. Mereu `false` fără cheie configurată. Starea se păstrează între lansări |
| `lockOrganizer()` | Iese din modul și uită datele de organizator de pe telefon |
| `sendAnnouncement(text: String, kind: AnnouncementKind, validMinutes: Int) async throws -> Announcement` | Semnează și trimite un anunț. Aruncă `AnnouncementError` |
| `savePlace(_ draft: PlaceDraft, id: String?) async throws -> String` | Creează (`id == nil`) sau înlocuiește un loc; întoarce id-ul. Aruncă `VenueError` |
| `deletePlace(id: String) async throws` | Șterge un loc. Aruncă `VenueError` |
| `venueStats() async throws -> VenueStats` | Totaluri anonime pentru organizator. Aruncă `VenueError` |
| `setMeetingPoint(_ point: Coordinate)` | Există, dar nu face nimic |
| `sendSOS() async` | Există, dar nu face nimic |

Cele patru apeluri de organizator cer modul deblocat; ce aruncă fiecare, în ce ordine, e în pasul 17.

### Construire și configurare

| Tip sau membru | Ce face |
| --- | --- |
| `FriendFinderFactory.make(configuration:internet:crowd:venue:) -> any FriendFinder` | Creează modulul; o dată, sincron, la lansare. Parametri: `configuration: FriendFinderConfiguration = FriendFinderConfiguration()`, `internet: (any InternetTransport)? = nil`, `crowd: (any CrowdService)? = nil`, `venue: (any VenueService)? = nil` |
| `FriendFinderConfiguration()` | Configurarea implicită |
| `.bluetoothSendInterval` | Secunde între poziții pe Bluetooth; 3 |
| `.internetSendInterval` | Secunde între poziții pe internet; 7. Publicarea pleacă odată cu prima trimitere Bluetooth de după interval, deci la 9 s cu valorile implicite |
| `.internetMoveThresholdMeters` | Deplasarea care grăbește o publicare; 20 m |
| `.internetFetchInterval` | Secunde între citiri de pe internet; 5 |
| `.profileEveryNthPosition` | Un profil (nume) cu fiecare a N-a poziție; 20 |
| `.freshness` | Pragurile de vechime; `.standard` |
| `.keychainService` | Serviciul Keychain; `"app.findme.FriendFinderKit"` |
| `.organizerPublicKeyHex` | `String?`; cheia publică Ed25519 a organizatorului, 64 de caractere hexazecimale; implicit `nil`. O valoare invalidă contează ca `nil` |
| `InternetTransport` | Protocolul transportului pe internet: `publish(_:group:)`, `fetch(group:since:)` |
| `CrowdService` | Protocolul serviciului de aglomerație: `report(_:)`, `counts(around:radius:)` (secțiunea 4) |
| `VenueService` | Protocolul serviciului de locuri și anunțuri: `places()`, `savePlace(id:draft:cells:organizerToken:)`, `deletePlace(id:organizerToken:)`, `announcements()`, `publishAnnouncement(parts:)`, `stats(organizerToken:)` (secțiunea 4) |
| `VenueErrorConvertible` | Pentru erorile unui `VenueService` propriu: `var venueError: VenueError { get }` |
| `BackendConfiguration`, `BackendError`, `HTTPInternetTransport`, `HTTPCrowdService`, `HTTPVenueService` | În produsul `FriendFinderHTTP`, nu în `FriendFinderKit` (secțiunea 4) |

### Tipuri de date

| Tip | Membri |
| --- | --- |
| `FriendState` | `id: FriendID`, `name: String` (gol până sosește profilul), `coordinate: Coordinate?`, `updatedAt: Date?` (ora poziției GPS), `source: Source`, `battery: UInt8?` (0–100), `accuracyMeters: Double?`, `isPaused: Bool`, `freshness(at:thresholds:) -> Freshness?` |
| `Source` | `.internet`, `.bridge`, `.bluetooth` |
| `SelfState` | `coordinate: Coordinate?`, `accuracyMeters: Double?`, `headingDegrees: Double?` (0..<360 față de nordul geografic), `updatedAt: Date?`. `SelfState()` dă o stare cu toate câmpurile `nil` |
| `FriendFinderStatus` | Câmpurile de mai jos |
| `BluetoothStatus` | `.unknown`, `.unsupported`, `.unauthorized`, `.poweredOff`, `.ready` |
| `LocationPermission` | `.notDetermined`, `.denied`, `.whenInUse`, `.always` |
| `GroupSummary` | `tag` (`GroupTag`), `myID` (`FriendID` propriu); `init(tag:myID:)` |
| `FriendFinderEvent` | `.pingReceived(from: FriendID, name: String, at: Date)`, `.announcementReceived(Announcement)` |
| `Diagnostics`, `Diagnostics.Link` | Vezi secțiunea 9 |
| `Freshness` | `.live`, `.recent`, `.old` |
| `FreshnessThresholds` | `liveMaxAge` (60 s), `recentMaxAge` (600 s), `.standard`, `freshness(ofAge:)` |
| `Coordinate` | `latitude`, `longitude`, în grade WGS-84 |
| `FriendID` | Identificatorul unui membru, aleatoriu, 8 octeți: `rawValue`, `bytes`, `description` (hex), `init(rawValue:)`, `init?(bytes:)`, `random()` |
| `GroupTag` | `rawValue`, `bytes`, `hexString` (16 caractere), `init(rawValue:)`, `init?(bytes:)` |
| `GroupInvite` | `inviterName`, `qrPayload`, `init(qrPayload:) throws`; afișat, ascunde cheia |
| `FriendFinderError` | `.invalidInvite`, `.noGroup`, `.bluetoothUnauthorized`, `.locationUnauthorized`. `.noGroup` e declarat, dar pachetul nu-l aruncă nicăieri |
| `AnnouncementError` | `.notOrganizer`, `.textTooLong`, `.emptyText`, `.invalidDuration` |
| `VenueError` | `.notOrganizer`, `.invalidPlace`, `.unavailable` |
| `Geo` | `distanceMeters(from:to:)`, `bearingDegrees(from:to:)`, `relativeAngle(bearing:heading:)` |
| `PositionFilter` | `init()`, `update(coordinate:horizontalAccuracy:fixTime:receivedAt:) -> PositionFilter.Output`, `static resetGap`; `Output`: `coordinate`, `didReset`, `isStationary` (pasul 10 bis) |
| `CrowdSnapshot`, `CrowdCellState`, `CrowdCell`, `CrowdLevel` | Pasul 14 |
| `CrowdReport`, `CrowdCounts` (cu `CrowdCounts.CellCount`) | Tipurile pe care le schimbă un `CrowdService` cu modulul: `CrowdReport(cell:token:)`; `CrowdCounts(total:cells:serverTime:)` |
| `Announcement`, `AnnouncementKind` | Pasul 15 |
| `PlacesSnapshot`, `Place`, `PlaceCategory`, `PlaceDraft` | Pasul 16 și 17. `PlaceDraft(name:category:coordinate:radiusMeters:)`, câmpurile modificabile; `validated() throws -> PlaceDraft`; `PlaceDraft.nameLengthRange` (1...60) și `.radiusRange` (10...500) |
| `RawPlace` | Un loc așa cum îl dă un `VenueService`, înainte de validare: `id`, `name`, `category` (text), `coordinate`, `radiusMeters`, `cells`, `count` |
| `VenueStats`, `VenueStats.Sample` | Pasul 17 |

`FriendFinderStatus`, toate câmpurile (`public var`, ca în cod):

| Câmp | Tip | Valoare implicită | Ce înseamnă |
| --- | --- | --- | --- |
| `isRunning` | `Bool` | `false` | `start()` s-a încheiat și `stop()` nu s-a chemat de atunci |
| `bluetooth` | `BluetoothStatus` | `.unknown` | Starea radioului și a permisiunii Bluetooth |
| `location` | `LocationPermission` | `.notDetermined` | Starea permisiunii de locație |
| `internetReachable` | `Bool` | `false` | `true` după o publicare sau o citire reușită recent |
| `nearbyLinkCount` | `Int` | `0` | Legături Bluetooth deschise |
| `isSharing` | `Bool` | `true` | Dacă telefonul își trimite acum poziția prietenilor |
| `sharingResumesAt` | `Date?` | `nil` | Când se schimbă partajarea, dacă e programat |
| `displayName` | `String` | `""` | Numele văzut de ceilalți |
| `group` | `GroupSummary?` | `nil` | Grupul curent; `nil` fără grup |
| `isCrowdSharing` | `Bool` | `false` | Alegerea din `setCrowdSharing(_:)`; raportările pleacă doar cât e pornită, modulul rulează cu `CrowdService` și locația e permisă |
| `crowdAvailable` | `Bool` | `false` | S-a dat un `CrowdService` |
| `nearbyPhoneCount` | `Int` | `0` | Estimare locală: sesiuni Bluetooth distincte auzite în ultimele 60 s, din orice grup sau fără grup; `0` când modulul nu rulează |
| `isOrganizer` | `Bool` | `false` | `unlockOrganizer(code:)` a reușit și `lockOrganizer()` nu s-a chemat de atunci |
| `venueAvailable` | `Bool` | `false` | S-a dat un `VenueService` |
| `announcementsAvailable` | `Bool` | `false` | E configurată o cheie publică de organizator validă |

`FriendFinderStatus` are un inițializator public cu toate câmpurile, în ordinea din tabel, fiecare cu valoarea implicită de mai sus.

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

Aceleași rânduri ajung în jurnalul sistemului, subsistemul `app.findme.FriendFinderKit`, categoriile `bluetooth`, `mesh`, `transport`, `engine`, `location`, `crypto`, `crowd`, `venue`. Se văd în aplicația Console de pe Mac, cu telefonul conectat.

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

**Fluxul `crowd` rămâne gol.**
`status.crowdAvailable == false`: nu s-a dat `crowd:` în `make`. Altfel: modulul trebuie să ruleze (`isRunning`), să aibă poziție (`location` nu e `.denied` și `me` dă o poziție) și backend-ul să răspundă. Backend-ul lasă afară celulele cu mai puține telefoane decât `FF_MIN_COUNT` (implicit 3), deci cu 1–2 telefoane de test lista de celule poate fi goală; pentru teste porniți backend-ul cu `FF_MIN_COUNT=1`. Alegerea din `setCrowdSharing(_:)` nu schimbă ce vezi, doar ce trimiți.

**Nu apar anunțuri.**
`status.announcementsAvailable == false`: `organizerPublicKeyHex` lipsește sau nu e o cheie validă de 64 de caractere hexazecimale. Altfel, anunțul nu s-a semnat cu codul care dă acea cheie, sau nu a ajuns încă (prin Bluetooth sosește de la un vecin care îl are; prin backend, la circa 30 s, doar cu `VenueService`). Un anunț cu semnătură greșită sau incomplet nu se arată nicăieri.

**`places` rămâne gol.**
`status.venueAvailable == false`: nu s-a dat `venue:` în `make`. Altfel verificați că organizatorul a salvat locuri și că adresa backend-ului răspunde.

**`unlockOrganizer(code:)` dă `false`.**
Fără cheie publică configurată dă mereu `false`; cu cheie, codul trebuie să fie cel din care a fost derivată, scris exact (diferă literele mari de cele mici, contează și cratimele).

**`savePlace`, `deletePlace` sau `venueStats` aruncă.**
`VenueError.notOrganizer`: modul blocat sau jetonul refuzat de backend (cheia publică din aplicație și `FF_ORGANIZER_PUBKEY`/`FF_ORGANIZER_TOKEN` din backend nu vin din același cod). `.invalidPlace`: numele, raza sau coordonata nu respectă regulile din pasul 17. `.unavailable`: fără `venue:`, fără rețea, sau backend-ul a răspuns altceva decât 2xx, 400 sau 403, de exemplu 503 (rutele de organizator sunt oprite pe server).

## 10. Modul organizator pe telefon: Regia pe mobil

Pagina de start a modului organizator (`FriendFinderDemo/Sources/Organizer/Regie/`) arată ca Regia, unealta organizatorului de pe Mac (`Tools/regie`). Decizii: 116, 117, 118.

- **Antet:** numele festivalului din temă, eticheta „DATE DEMO”, ziua (Vineri, Sâmbătă, Duminică) și butonul „Închide”.
- **Bara de secțiuni** (se derulează lateral): LIVE, HARTĂ, LOCURI, GRUPURI, CAMPANII, ANUNȚURI, UNELTE. În `RegieHomeScreen.swift` și în `RegiePhoneSection` e un loc comentat „INTEGRATOR” pentru paginile „Trafic” și „Raport sponsor”.
- **LIVE:** numărul mare „persoane în festival acum”, harta de căldură (aceleași celule, numere și „sub 10” ca în Regie; conturul sălii alb, halele numerotate), „Curba zilei” (linia de până acum în accent, cursorul și vârful), „Pe locuri, acum” și bara de redare fixată jos (redare sau pauză, cursor, x1 x2 x5, ora simulată).
- **LOCURI, GRUPURI, CAMPANII:** aceleași numere, aceleași cuvinte (`AnalyticsStrings`) și aceeași ordine a blocurilor ca în Regie. La CAMPANII ratele sunt bare orizontale, cu numele campaniei pe linia ei. Campaniile arătate sunt cele ale zilei; trimiterea nu are un al doilea drum: „Trimite o campanie” deschide compunerea reală de anunțuri.
- **ANUNȚURI:** numărul anunțurilor în vigoare și „Compune un anunț” (ecranul real). **LOCURI** are „Editează locurile” (editorul real).
- **HARTĂ:** deschide pe tot ecranul `CrowdMapScreen` (harta cu puncte și simularea rețelei), nemodificată.
- **UNELTE:** cele trei ecrane de dinainte, neschimbate, într-o fereastră: „Anunțuri, tipare și oferte” (compunere, tipare, oferte, schimbarea de program), „Editorul de locuri”, „Panoul serverului” (numerele serverului, Bluetooth, blocarea modului). Drop Sync a rămas unde era, în Profil, lângă comutatorul de organizator.
- **Date:** copii ale codului din `Tools/regie/Sources/RegieCore/Analytics` și ale setului `demo-nibiru-3-zile.json` în `Organizer/Regie/Data`; `scripts/check-regie-copy.sh` verifică că nu diferă de original. `-FFOrgTab places|announcements` deschide direct ecranul vechi; `dashboard` nu mai are o filă de arătat.
- **Limite:** doar un set de date (Nibiru, 3 zile), simulat; fără export CSV pe telefon; paginile au fost randate pe Mac, nu pe telefon.


## ID-ul Meta pentru „Pune la story” (aplicație gazdă)

Instagram cere, la `instagram-stories://share`, ID-ul Meta al aplicației care trimite (`source_application`). Aplicația gazdă îl înregistrează la developers.facebook.com și îl pune în `FF_INSTAGRAM_APP_ID` (xcconfig; ajunge în Info.plist `FFInstagramAppID`). Gol, se trimite bundle identifier-ul. Gazda își pune și pozele proprii (nume în `FestivalBrand.photos`, credit în `photoCredit`, ediția în `edition`); fără ele cărțile desenează modelul geometric.
