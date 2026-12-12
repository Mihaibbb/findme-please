# Găsirea prietenilor la Nibiru: plan de design pentru integrare

Dec 12, 2026 · @Tudorescu Ioan Daniel

## Pe scurt

Funcția îi arată unui vizitator încotro și cât de departe e un prieten din grupul lui, chiar când rețeaua mobilă e supraîncărcată. Poziția circulă pe internet când există semnal și prin Bluetooth, din telefon în telefon, când nu există.

- **Ce construim acum:** un demo iOS de sine stătător, instalat prin cablu, pe trei iPhone-uri.
- **Ținta:** un modul nativ în aplicația Nibiru, pe iOS și Android, afișat ca strat de prieteni pe harta existentă.
- **Stadiu:** plan de design. Nicio valoare de rază, livrare sau consum nu e încă măsurată.

Demo-ul arată experiența, nu scara. Scara depinde de câți vizitatori au funcția pornită, deci de aplicația oficială.

## Cum funcționează

Internetul duce poziția pe drumul lung. Bluetooth-ul acoperă doar distanța până la cel mai apropiat telefon cu semnal.

Drumul unei poziții:

```
                internet               internet          Bluetooth, 1–7 salturi
[Cel care caută] ─────► [Server sau relee] ─────► [Telefon-punte] ─────► [Prietenul]
 are semnal sau nu       doar date criptate        cu semnal, în zonă     fără semnal
        │                                                                      ▲
        └────── sub ~30 m: Bluetooth direct, apoi UWB pentru ultimii metri ────┘
```

Straturile aplicației (același nucleu sub două interfețe):

```
[Aplicația demo (SwiftUI)]          [Aplicația Nibiru (modul nativ)]
            │                                      │
            ▼                                      ▼
┌──────── Nucleu comun: pachet Swift pe iOS, bibliotecă Kotlin pe Android ────────┐
│ [Protocol de localizare]     [Criptare de grup]        [Poziție GPS]            │
│  ID, poziție, oră, baterie    cheie comună, din QR      citită rar, fără semnal │
│                                                                                 │
│ [Manager de transport]                                                          │
│  trimite pe internet și prin Bluetooth; un telefon cu semnal face puntea        │
│                                                                                 │
│ [Transport internet]                      [Transport Bluetooth]                 │
│  backend Nibiru (în demo: relee Nostr)     mesh BLE pornit din codul Bitchat    │
└─────────────────────────────────────────────────────────────────────────────────┘
```

Un telefon fără semnal își emite poziția prin Bluetooth. Primul telefon cu semnal din jur o urcă pe internet, de unde o ia telefonul care caută.

Reguli de funcționare:

- Fiecare telefon publică poziția pe internet când prinde semnal și o emite prin Bluetooth mereu.
- Un telefon cu semnal urcă pe internet pachetele auzite prin Bluetooth.
- Pachetul are circa 24 de octeți: identificator, poziție, oră, baterie. E criptat cu cheia grupului, schimbată prin QR.
- Retransmisia prin Bluetooth e limitată la 7 salturi, cu deduplicare.
- Sub circa 30 m, telefoanele vorbesc direct.

## Demo-ul iOS

Demo-ul e o aplicație SwiftUI subțire peste un pachet Swift care conține toată logica. Pachetul e partea care se mută mai târziu în aplicația Nibiru.

| În demo | În afara demo-ului |
| --- | --- |
| Împerechere prin cod QR, față în față | Android |
| Busolă: săgeată, distanță, vechimea poziției | Mesh pe mai multe salturi, la scară |
| Poziție pe internet, când ambii au semnal | Retransmisie din fundal |
| Poziție prin Bluetooth, cu telefonul prietenului în mod avion | Hartă offline |
| Punte: al treilea telefon, cu semnal, urcă poziția pe internet | Direcție precisă prin UWB |
| „Vino la mine”: telefonul prietenului vibrează și arată cine îl caută | SOS, conturi, server propriu |

Trei reguli țin integrarea ușoară:

1. **Logica stă în pachet, nu în aplicație.** Ecranele demo-ului cheamă doar interfața publică de mai jos.
2. **Transportul pe internet e în spatele unei interfețe.** În demo folosește relee Nostr publice, deja prezente în codul [Bitchat](https://github.com/permissionlesstech/bitchat). La integrare devine un endpoint al backend-ului Nibiru.
3. **Demo-ul nu are conturi.** Identitatea e un nume plus cheia de grup din QR, ca să se poată lega de contul Nibiru.

## Interfața modulului

Aplicația gazdă vede opt apeluri și un flux de date. Bluetooth-ul, criptarea și transporturile rămân în modul. Numele de mai jos sunt o propunere, nu cod existent.

```swift
public protocol FriendFinder {
    func start() async throws                      // cere permisiunile și pornește transporturile
    func stop()
    func createGroup() -> GroupInvite              // datele pentru codul QR
    func join(_ invite: GroupInvite) throws        // dintr-un QR scanat
    var friends: AsyncStream<[FriendState]> { get }
    func ping(_ friend: FriendID) async            // „Vino la mine”
    func setMeetingPoint(_ point: Coordinate)
    func setSharing(_ on: Bool, until: Date?)      // pauză sau durată limitată
    func sendSOS() async
}

public struct FriendState {
    public let id: FriendID
    public let name: String
    public let coordinate: Coordinate?             // nil = nicio poziție primită
    public let updatedAt: Date?                    // pentru „acum 4 min”
    public let source: Source                      // .internet, .bridge, .bluetooth
}
```

Transportul pe internet e singura piesă pe care o scrie integrarea:

```swift
public protocol InternetTransport {
    func publish(_ packet: Data, group: GroupTag) async throws
    func fetch(group: GroupTag, since: Date) async throws -> [Data]
}
```

- **`packet`** e un bloc criptat de câteva zeci de octeți. Serverul nu îl poate citi.
- **`GroupTag`** e un identificator derivat din cheia grupului. Serverul nu află cine e în grup.
- **Păstrare:** cel mult 10 minute per pachet, fără istoric.

Pe Android, aceeași interfață se reproduce într-o bibliotecă Kotlin. Dacă aplicația Nibiru e scrisă în React Native sau Flutter, cele două biblioteci se expun printr-un modul nativ subțire.

## Ce ne trebuie de la integrare

Modulul are nevoie de patru lucruri din aplicația gazdă: permisiuni, un endpoint, date de hartă și un loc în interfață.

### Permisiuni iOS

| Cheie în Info.plist | La ce folosește |
| --- | --- |
| `NSBluetoothAlwaysUsageDescription` | Schimbul de poziții prin Bluetooth |
| `NSLocationWhenInUseUsageDescription`, `NSLocationAlwaysAndWhenInUseUsageDescription` | Poziția, inclusiv cu aplicația în fundal |
| `NSCameraUsageDescription` | Scanarea codului QR |
| `UIBackgroundModes`: `bluetooth-central`, `bluetooth-peripheral`, `location` | Emisie, scanare și poziție în fundal |

Bluetooth-ul în fundal și locația „Always” cer justificare la review-ul App Store. Funcția ar trebui să stea în spatele unui comutator de la distanță, ca o respingere să nu blocheze restul aplicației.

### Backend

Două rute sunt suficiente: una primește un pachet criptat pentru un `GroupTag`, cealaltă întoarce pachetele unui `GroupTag` de la un moment dat încoace. Rutele pot folosi autentificarea existentă a aplicației pentru limitarea traficului. Conținutul pachetelor rămâne necitibil pentru server.

### Hartă și interfață

- Datele hărții: scene, intrări, puncte medicale, apă, ieșiri.
- Un comutator „Prieteni” pe harta interactivă.
- O intrare „Adaugă-ți grupul” pe ecranul biletului.
- Numele utilizatorului, din contul Nibiru.

### Întrebări pentru echipa aplicației

- [ ] În ce e scrisă aplicația: nativ, React Native sau Flutter?
- [ ] Care sunt versiunile minime de iOS și Android?
- [ ] Contul conține vârsta utilizatorului?
- [ ] Există comutatoare de la distanță (feature flags)?
- [ ] Cine răspunde de declarațiile de confidențialitate din App Store și Google Play?

## Milestone-uri

Planul are șapte milestone-uri. Primele trei duc la demo și se fac doar pe iOS; integrarea începe la al cincilea.

| # | Milestone | Ce livrăm | Criteriu de trecere | Cine |
| --- | --- | --- | --- | --- |
| M1 | Bluetooth direct | Două iPhone-uri își trimit poziția prin Bluetooth; săgeată și distanță pe ecran | Poziția ajunge în sub 10 secunde la 20 m, cu un telefon blocat în buzunar | Echipa demo |
| M2 | Internet și punte | Publicare prin relee Nostr; al treilea telefon urcă pe internet ce aude prin Bluetooth | Cu un telefon în mod avion, poziția lui ajunge la celălalt prin punte | Echipa demo |
| M3 | Demo | Cod QR, busolă cu vechimea poziției, „Vino la mine” | Cinci oameni care n-au văzut aplicația se găsesc într-un parc fără explicații | Echipa demo |
| M4 | Măsurători | Raza Bluetooth, livrarea din fundal, consumul de baterie, pe iPhone | Un raport cu cifre; ele decid dacă iPhone-ul poate retransmite din buzunar | Echipa demo |
| M5 | Modul integrabil | Pachetul Swift cu interfața de mai sus; transportul pe internet mutat pe backend-ul Nibiru | Un build intern al aplicației Nibiru arată grupul pe hartă | Echipa demo și integrarea |
| M6 | Android | Bibliotecă Kotlin pe același protocol | iPhone și Android schimbă poziții în ambele direcții, cu aplicațiile în fundal | Echipa demo și integrarea |
| M7 | Pilot | Funcția pornită la cerere, la un eveniment mic din sezonul 2027 | Rata de găsire și consumul, măsurate pe public real | Nibiru și echipa demo |

Demo-ul către Nibiru are loc după M3. Pragurile de 10 secunde și 20 m sunt valori de pornire. Milestone-urile nu au încă date.

## Riscuri și întrebări deschise

Șapte riscuri sunt cunoscute. Niciunul nu blochează demo-ul; primele patru trebuie închise înainte de pilot.

| Risc | Efect | Ce facem |
| --- | --- | --- |
| Retransmisia iOS din fundal e nemăsurată | iPhone-urile din buzunare pot să nu ajute mesh-ul | Măsurăm la M4. Dacă e slabă, releele sunt telefoanele Android |
| Android are 72,5% din telefoanele din România ([Statcounter](https://gs.statcounter.com/os-market-share/mobile/romania), noiembrie 2026) | Fără Android, funcția acoperă cam un sfert din public | M6 înainte de pilot |
| Codul [Bitchat pentru Android](https://upd.dev/permissionlesstech/bitchat-android) are licența GPLv3 | Nu poate intra ca atare într-o aplicație închisă | Bibliotecă Kotlin proprie, pe același protocol; confirmare juridică |
| Vizitatori de 14–15 ani | Consimțământul pentru locație cere acordul părintelui sub 16 ani ([Bird & Bird](https://childreninthedigitalworld.twobirds.com/home/romania)) | Funcția pornește doar de la 16 ani, după vârsta din cont, până la o soluție juridică |
| Adopția | Mesh-ul are nevoie de câteva procente din public cu funcția pornită | Invitație la cumpărarea biletului și la intrarea în incintă |
| Releele Nostr publice | Fără garanții de viteză sau disponibilitate | Folosite doar în demo; înlocuite cu backend-ul Nibiru la M5 |
| Regula de retransmisie în mulțime | Suprimarea simplă a copiilor poate opri propagarea | Regulă pe nivel de salt, în validare în simulator |

Analiza completă, cu sursele, e într-un document separat: [Găsirea prietenilor la festival fără semnal: analiză și plan de design](https://claude.ai/artifact/T9RA8a7hPfq32RYF8uQw3q).
