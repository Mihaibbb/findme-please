# Plan de execuție: demo iOS „Găsirea prietenilor”

12 dec 2026 · stadiu: plan revizuit după critică, în așteptarea confirmării · sursă de adevăr pentru arhitectură: [DESIGN.md](DESIGN.md)

Planul acoperă milestone-urile M1–M3 din DESIGN.md. Se bazează pe patru rapoarte de explorare a codului Bitchat (commit `669d5ea`, 11 dec 2026, licență Unlicense verificată la clonare) și pe o critică făcută de un subagent Opus care nu a participat la plan (secțiunea 10).

## 1. Ce am aflat din Bitchat

| Zonă | Constatare | Consecință |
| --- | --- | --- |
| Strat BLE | Nu există o clasă de „link layer”. `BLEService` (843 de linii plus ~20 de extensii, 19.000 de linii în folder) ține ambii manageri CoreBluetooth și tot chatul. | Extragem un strat de legătură nou din extensiile `LinkLayerCentralRole`, `LinkLayerPeripheralRole` și din `BLERadioController`. E partea cea mai grea din M1, împărțită în patru sarcini. |
| Piese BLE aproape curate | `BLEConnectionScheduler` și bufferele de ieșire depind doar de constante. `NotificationStreamAssembler`, `BLEInboundWriteBuffer` și `BLELinkStateStore` depind și de tipuri din pachetul `BitFoundation` (`BinaryProtocol`, `BitchatPacket`, `PeerID`). | Le copiem cu testele lor, împreună cu un subset din `BitFoundation`. Jurnalul `BitLogger` îl înlocuim cu `os.Logger`. |
| State restoration | Există și e tratat atent (handleri `willRestoreState` pe ambele roluri, redescoperire amânată până la `poweredOn`). | Îl păstrăm, cu identificatori proprii. |
| Format pachet | Antet de 14 octeți plus 8 octeți de expeditor. Semnătură Ed25519 de 64 de octeți, legată de identitatea Noise. Completare la 256 de octeți pentru unele tipuri. | Păstrăm antetul. Renunțăm la semnătură (autenticitatea vine din criptarea de grup) și la completare. |
| Retransmisie | `RelayController.decide` alege doar TTL-ul și întârzierea. Deduplicarea, programarea, anularea la copie și evitarea legăturii de intrare stau în `BLEService`, legate de registrul de vecini, care se umple din pachetele „announce”. | Regula rămâne cea din Bitchat, dar codul din jurul ei se rescrie (decizia D6). |
| Fragmentare | Se aplică doar când pachetul depășește limita de scriere a legăturii. | Cadrele noastre au 82–95 de octeți. Scoatem fragmentarea; un test verifică limita de 180 de octeți pentru fiecare tip. |
| Nostr | `NostrRelayManager` e legat de Tor în 22 de locuri și de favorite, locație, follows. | Păstrăm piesele curate și scriem un client de relee subțire (decizia D5). Tor (pachetul Arti, 21 MB) iese complet. |
| Semnături Nostr | Nostr cere Schnorr pe secp256k1; CryptoKit nu îl are. Bitchat vendorizează sursa C `libsecp256k1` v0.7.1 (MIT) într-un pachet local. | Decizia D1. |
| Locație | Bitchat folosește doar „When In Use”, fără fundal. | Sursa de poziție o scriem noi. |
| Cont plătit | Push, app groups, associated domains, push-to-talk cer cont plătit. Toate țin de chat. | Nu preluăm niciun entitlement. Rămân doar chei de Info.plist. |
| Proiect Xcode | Întreținut manual, cu foldere sincronizate. | Folosim aceeași schemă: un `.pbxproj` mic, scris de mână. |

## 2. Starea mașinii de lucru

- **Xcode nu e instalat.** Există doar Command Line Tools (Swift 6.2) pe macOS 26.5. Discul de boot are 5,6 GB liberi; discul extern are 677 GB.
- **Ce pot verifica fără Xcode:** pachetul se compilează și testele rulează pe macOS. Am verificat pe un pachet de probă: Swift Testing merge cu trei opțiuni suplimentare, pe care le pun în `scripts/test.sh`.
- **Ce nu pot verifica fără Xcode:** compilarea aplicației iOS, ramurile `#if os(iOS)` din pachet (inclusiv state restoration) și instalarea pe telefon.
- **Proiectul stă într-un repo Git părinte** (`/Volumes/KINGSTON-APFS/Projects`, ramura `prod`). Creez un repo propriu în `findme-please/`.

Xcode e necesar înainte de primul test pe telefon (sfârșitul lui M1). Până atunci, logica din pachet avansează fără el.

## 3. Structură

```
findme-please/
├── docs/                      DESIGN, PLAN, WIRE_FORMAT, DECISIONS, LATER, THIRD_PARTY, TESTS_DEVICE, HANDOFF
├── scripts/test.sh            rulează testele pachetului
├── FriendFinderKit/           pachet Swift, fără ecrane
│   ├── Package.swift          iOS 17, macOS 14 (macOS doar pentru teste)
│   ├── Sources/
│   │   ├── FriendFinderKit/           nucleul
│   │   │   ├── API/                   protocolul public, tipurile publice, configurarea
│   │   │   ├── Protocol/              pachetele de poziție, profil, ping; codare binară
│   │   │   ├── Crypto/                cheie de grup, derivări, sigilare, invitație
│   │   │   ├── Location/              sursa de poziție: CoreLocation
│   │   │   ├── Mesh/                  cadru, deduplicare, retransmisie
│   │   │   ├── Bluetooth/             strat de legătură CoreBluetooth
│   │   │   ├── Transport/             manager de transport, punte, InternetTransport
│   │   │   └── Engine/                implementarea FriendFinder, starea grupului
│   │   ├── FriendFinderNostr/         InternetTransport peste relee Nostr (doar demo)
│   │   └── CLibSecp256k1/             sursă C vendorizată, folosită doar de FriendFinderNostr
│   └── Tests/                 testele și transporturile false, în memorie
└── FriendFinderDemo/          aplicație SwiftUI; importă doar produsele pachetului
```

### Straturi și protocoale interne

```
FriendFinder (public)
   └── Engine ── GroupStore (Keychain) ── LocationSource (protocol) ── Clock (protocol)
          └── TransportManager ── InternetTransport (public; Nostr sau fals)
                 └── MeshRelay (dedup, TTL, retransmisie)
                        └── LinkLayer (protocol; CoreBluetooth sau rețea falsă în memorie)
```

Testele rulează motorul real de retransmisie peste o rețea falsă cu mai multe noduri și cu ceas controlat. Doar stratul CoreBluetooth, sursa CoreLocation și socketurile rămân neacoperite de teste automate.

### Format pe fir

Specificația pe octeți, cu vectori de test, stă în `docs/WIRE_FORMAT.md` și se îngheață înainte de sarcinile paralele.

| Strat | Conținut | Octeți |
| --- | --- | --- |
| Poziție, în clar | versiune 1, ID membru 8, ora poziției 4, latitudine 4, longitudine 4, precizie 1, baterie 1, steaguri 1 | 24 |
| Bloc sigilat | ChaChaPoly din CryptoKit: nonce 12 + text cifrat 24 + etichetă 16 | 52 |
| Cadru Bluetooth | antet Bitchat 14 (tip, TTL, ora trimiterii, lungime) + expeditor 8 + `GroupTag` 8 + bloc 52 | 82 |
| Pachet internet | steaguri 1 (bit „urcat de punte”) + același cadru, cu TTL 0 | 83 |

- **Cheia de grup:** 32 de octeți aleatorii, doar în QR și în Keychain. Cheia de criptare și `GroupTag` se derivă din ea cu HKDF-SHA256, cu etichete diferite.
- **Date autentificate:** tot antetul în afară de TTL, plus `GroupTag`. Un cadru vechi cu antet rescris nu trece de verificare.
- **Două ore:** ora trimiterii, în antet, și ora poziției, în blocul criptat. Un telefon care stă pe loc trimite mereu cadre noi, cu aceeași poziție.
- **Reluare:** un cadru e ignorat dacă ora trimiterii nu e mai nouă decât ultima primită de la același membru pentru același tip, sau dacă e cu peste 120 de secunde în viitor.
- **Expeditorul din antet** e un număr aleatoriu, generat la fiecare pornire. Nu e legat de identitate.
- **ID-ul de membru** e aleatoriu, generat la intrarea în grup.
- **Profil:** ID și nume de cel mult 24 de octeți, criptat la fel. Se trimite la fiecare legătură nouă și la fiecare a douăzecea rundă de poziție (60 s), fie că poziția rundei a plecat pe Bluetooth, fie că nu (decizia 57).
- **Ping:** ID expeditor, ID țintă.
- **Salut de legătură:** la abonare, fiecare telefon trimite ID-ul lui de sesiune, doar vecinului direct. Înlocuiește „announce” din Bitchat, fără nume și fără chei, și dă numărul de vecini pe care îl folosește regula de retransmisie. Imediat după salut pleacă ultima poziție și profilul.

### Ritm de trimitere

- Runda de poziție: la 3 secunde, dintr-un temporizator. Sosirea unei poziții sau a unui cadru din grup declanșează și ea o rundă, dacă ultima e mai veche de 3 secunde (decizia 29).
- Bluetooth: la fiecare rundă cât timp telefonul se mișcă (cel puțin 5 m la 6 s, adică peste circa 0,8 m/s), la 6 secunde cât timp stă pe loc. Pauza, reluarea, schimbarea stării (poziție sau fără poziție) și orice poziție publicată pe internet pleacă și pe Bluetooth în runda lor (decizia 57).
- Internet: la 7 secunde, deci la 9 secunde cu ritmul rundelor, și la o deplasare de peste 20 m (decizia 54; inițial 20 de secunde). Rundele în care Bluetooth-ul e sărit nu schimbă publicările.
- Valorile stau în configurare, într-un singur loc.

### Locație și fundal

- `allowsBackgroundLocationUpdates = true`, `pausesLocationUpdatesAutomatically = false`, actualizări pornite cu aplicația în față. Altfel iOS oprește actualizările unui telefon care stă pe loc și suspendă aplicația.
- Aplicația cere întâi „When In Use”, apoi „Always”. Cu „When In Use” totul merge cât timp aplicația a fost deschisă o dată; după o relansare din fundal făcută de iOS, telefonul retransmite, dar nu are poziție nouă până e deschis.
- Managerii Bluetooth se creează sincron la lansare, din `AppDelegate`, doar dacă există un grup și permisiunea e deja dată. Cererea de permisiuni rămâne în `start()`.

### Nostr

- Eveniment de tip stocat, cu etichetă `x` = `GroupTag` în hex și etichetă `expiration` la 10 minute. E tiparul „courier drop” din Bitchat. Evenimentele efemere nu pot fi folosite: releele nu le stochează, deci `fetch(group:since:)` nu ar întoarce nimic.
- Cheie Nostr de unică folosință, generată la pornire.
- Conexiuni directe `URLSessionWebSocketTask` la releele implicite din Bitchat: `relay.damus.io`, `nos.lol`, `relay.primal.net`, `offchain.pub`.
- `fetch` e servit dintr-un abonament ținut deschis per grup, refăcut cu `since` după fiecare reconectare.
- „Am internet” se decide după publicările reușite, nu după starea rețelei raportată de sistem, care arată „conectat” și pe o rețea supraîncărcată.

## 4. Decizii care cer acordul tău

**D1. Cod C vendorizat și o țintă separată pentru Nostr.** Propun să preluăm `BitSecp256k1` din Bitchat (704 linii Swift plus sursa C `libsecp256k1`, MIT, 820 KB), folosit doar de `FriendFinderNostr`. Nu e o dependență la distanță, dar e cod terț cu altă licență decât Unlicense. Pachetul rămâne unul singur, cu două biblioteci: la integrare, aplicația gazdă leagă doar `FriendFinderKit`, iar codul C nu ajunge în ea. Fără secp256k1 nu există transport Nostr.

**D2. Adăugiri la interfața publică.** Interfața din DESIGN.md nu acoperă câteva lucruri de care demo-ul are nevoie. Propun adăugiri, fără să schimb ce există:

| Adăugire | De ce |
| --- | --- |
| `var me: AsyncStream<SelfState>` (poziție proprie, orientare) și funcții pure de distanță și direcție | Săgeata are nevoie de poziția și orientarea telefonului. Altfel aplicația ar citi singură CoreLocation, adică logică în afara pachetului. |
| `var events: AsyncStream<FriendFinderEvent>` cu `.pingReceived(from:at:)` | Aplicația trebuie să afle de „Vino la mine” ca să afișeze notificarea. |
| `var status: AsyncStream<FriendFinderStatus>` (Bluetooth, permisiuni, internet, legături active, grup curent) | Ecranul de permisiuni și indicatorul de stare. |
| `func leaveGroup()`, `func currentInvite() -> GroupInvite?` | Reafișarea QR-ului pentru al treilea om și ieșirea din grup. |
| `FriendState`: `battery`, `accuracyMeters`, `isPaused`, `func freshness(at:)` | Bateria e deja în pachet. Pragurile de vechime stau în configurare. |
| `FriendFinderConfiguration` și o funcție de construire care primește `InternetTransport` | Numele afișat, ritmul de trimitere, pragurile. |
| `var diagnostics: AsyncStream<Diagnostics>` (legături, limită de scriere, RSSI, ultimul cadru pe fiecare sursă) | Eu nu văd telefoanele; fără asta, un test picat nu poate fi depanat. |

Fiecare acces la un flux întoarce un flux nou, care pornește cu valoarea curentă. Două ecrane pot citi același flux fără să-și împartă valorile.

**D3. QR minimal în M1, nu în M3.** Două telefoane au nevoie de aceeași cheie ca să treacă testul din M1. Alternativa ar fi o cheie de test scrisă în cod, aruncată apoi. M3 păstrează finisarea ecranului de împerechere.

**D4. Identificatorul aplicației:** `app.findme.FriendFinderDemo`. Îl poți schimba înainte de prima instalare; după aceea rămâne fix.

**D5. Nostr: păstrăm piesele, nu managerul.** Instrucțiunea spune „păstrează transportul Nostr”. Păstrăm evenimentul, semnarea, tipurile de fir, adaptorul WebSocket și politica de reconectare. Managerul de relee îl scriem din nou, mic, fiindcă cel din Bitchat nu se poate despărți de Tor fără să fie rescris oricum.

**D6. Retransmisia: aceeași regulă, cod nou în jur.** Instrucțiunea spune „rămâne cea din Bitchat”. `RelayController` se copiază neschimbat: TTL 7, întârziere după numărul de vecini, anulare când se aude o copie. Codul care îl hrănește se rescrie, fiindcă în Bitchat depinde de identitățile de chat. O diferență rămâne: Bitchat nu retransmite mesajele publice cu semnătură invalidă, iar noi retransmitem orice cadru bine format, fiindcă un telefon străin de grup nu are cum să-l verifice. Compensăm cu o limită de ritm pe fiecare legătură.

## 5. Decizii luate

| Decizie | Motiv |
| --- | --- |
| Puntea lucrează într-un singur sens: Bluetooth spre internet. | Așa cere domeniul. Consecință: un „Vino la mine” nu ajunge la un prieten în mod avion decât prin Bluetooth. Sensul invers e notat în LATER.md. |
| Fără fragmentare și fără completare. | Toate cadrele au sub 100 de octeți; limita unei legături între iPhone-uri e de obicei 182 (de confirmat pe telefon, cu valoarea afișată în diagnostic). |
| Două telefoane pot avea două legături între ele. | Eliminarea legăturilor duble din Bitchat ține de identitatea de chat. Deduplicarea elimină copiile, iar vecinii se numără după ID-ul de sesiune, nu după legături. |
| Pragurile de conectare din Bitchat se relaxează pentru demo. | Cu valorile originale (8 s la conectare, pauză de 15 s după eșec, 30 s la semnal slab, coadă sub −90 dBm), o legătură la 20 m prin corp poate rata ținta de 10 secunde. Valorile stau într-un singur loc. |
| `GroupTag` fix pe durata grupului. | Un observator poate lega între ele cadrele aceluiași grup, fără să le citească. Rotirea e notată în LATER.md. |
| Pachetul importă UIKit doar pentru nivelul bateriei și pentru trecerea în fundal, în spatele unui protocol. | „Fără dependență de UI” îl citesc ca „fără ecrane”. Aplicația gazdă nu trebuie să anunțe ea starea. |
| Toată starea grupului într-un singur element de Keychain, cu acces „după prima deblocare”. | O relansare cu telefonul blocat trebuie să poată citi cheia. La prima pornire după reinstalare, elementul vechi se șterge. |
| Notificarea locală stă în aplicație, nu în pachet. | Aplicația gazdă are propriul sistem de notificări. Pachetul emite doar evenimentul. |
| Texte de interfață în română, identificatori în engleză. | Publicul demo-ului e românesc. |
| Swift 5 ca mod de limbaj, cu verificare strictă de concurență. | La fel ca Bitchat, ca fișierele preluate să se compileze cu modificări minime. |
| Jurnale prin `os.Logger`, cu coordonatele marcate private. | Nicio poziție în clar în jurnale. |

## 6. Sarcini

Fiecare sarcină e un commit. „Critic” înseamnă că intră în cod doar după review Opus.

### M1 · Bluetooth direct · ramura `m1-bluetooth-direct`

| # | Sarcină | Model, efort | Depinde de | Critic |
| --- | --- | --- | --- | --- |
| 1.0 | Repo, `Package.swift`, `scripts/test.sh`, clonă de referință Bitchat fixată pe commit, `WIRE_FORMAT.md`, schelet de documente | orchestrator | — | |
| 1.1 | Tipurile și protocolul public (semnăturile le dau eu în sarcină) | Sonnet, medium | 1.0 | |
| 1.2 | Pachetele de poziție, profil și ping: codare binară, teste dus-întors și de limite | Sonnet, medium | 1.1 | |
| 1.3 | Criptarea de grup: cheie, HKDF, sigilare, `GroupTag`, invitație ca text de QR; teste cu pachet modificat și cu altă cheie | Opus, high | 1.1 | da |
| 1.4 | Cadrul (subset din `BitFoundation`), deduplicare, retransmisie în jurul lui `RelayController`, salutul de legătură, limită de ritm, protocolul `LinkLayer`, rețea falsă, ceas controlat; teste de dedup, TTL și lanț de noduri | Opus, high | 1.1 | da |
| 1.5a | Piesele BLE aproape curate, cu testele lor: planificatorul de conexiuni, bufferele, asamblorul, starea legăturilor, constantele, jurnalul | Sonnet, medium | 1.4 (cadrul) | |
| 1.5b | Rolul periferic: serviciu GATT cu UUID propriu, reclamă, primire de scrieri, notificări | Opus, high | 1.5a | da |
| 1.5c | Rolul central: scanare, conectare, descoperire, abonare, scriere | Opus, high | 1.5b | da |
| 1.5d | State restoration, trecerea în fundal, crearea la lansare, fațada `LinkLayer` | Opus, high | 1.5c | da |
| 1.6 | Sursa de poziție: protocol, CoreLocation cu fundal și orientare, variantă falsă | Sonnet, medium | 1.1 | da |
| 1.7 | Motorul: starea grupului, temporizatorul de trimitere, primire, fluxurile publice, stările de vechime; doar Bluetooth | Opus, high | 1.2–1.6 | da |
| 1.8 | Aplicația: proiect Xcode, Info.plist, pornire din `AppDelegate`, ecran de nume, QR minimal, listă de prieteni, busolă | Sonnet, medium | 1.1; legare la 1.7 | pornirea |
| 1.9 | Aplicația: ecran de diagnostic, cu jurnal de copiat | Sonnet, medium | 1.7 | |
| 1.10 | Review de milestone | Opus, high | toate | |
| 1.11 | `TESTS_DEVICE.md` pentru M1, `THIRD_PARTY.md`, raport | orchestrator | 1.10 | |

În paralel, în worktree-uri separate: 1.2, 1.3, 1.4, 1.6 și ecranele din 1.8. Apoi 1.5a–1.5d, pe rând. Apoi 1.7 și 1.9.

### M2 · Internet și punte · ramura `m2-internet-bridge`

| # | Sarcină | Model, efort | Depinde de | Critic |
| --- | --- | --- | --- | --- |
| 2.0 | Vendorizarea secp256k1, cu verificarea sumelor de control (doar cu D1 aprobat) | Sonnet, medium | — | |
| 2.1 | Piesele Nostr preluate și clientul de relee fără Tor; teste cu conexiune falsă | Sonnet, high | 2.0 | da |
| 2.2 | `NostrInternetTransport`: publicare, abonament, tratarea refuzurilor; test opțional pe relee reale, rulat de pe Mac | Sonnet, high | 2.1 | da |
| 2.3 | Managerul de transport: internet când există, Bluetooth mereu, cea mai nouă poziție câștigă, eticheta de sursă | Opus, medium | M1 | da |
| 2.4 | Puntea: urcă pe internet cadrele auzite, cu deduplicare și limită de ritm; testul cu trei noduri | Opus, medium | 2.3 | da |
| 2.5 | Aplicația: sursa poziției și starea internetului pe ecran | Sonnet, medium | 2.3 | |
| 2.6 | Review, `TESTS_DEVICE.md` pentru M2, raport | Opus, high; orchestrator | toate | |

Sarcina 2.2 verifică de pe Mac, înainte de testul pe telefoane, dacă releele acceptă tipul de eveniment ales și cât de repede îl întorc. Nu reproduce încărcarea de la un festival.

### M3 · Demo · ramura `m3-demo`

| # | Sarcină | Model, efort | Depinde de | Critic |
| --- | --- | --- | --- | --- |
| 3.1 | „Vino la mine” în pachet: trimitere pe ambele transporturi, deduplicare, fluxul `events` | Sonnet, high | M2 | da |
| 3.2 | Pauza de partajare în pachet, cu durată și cu cadru de „în pauză” | Sonnet, medium | M2 | |
| 3.3 | Aplicația: cererea permisiunii de notificări, notificare locală cu sunet la ping, și din fundal | Sonnet, medium | 3.1 | da |
| 3.4 | Aplicația: butonul „Vino la mine”, comutatorul de pauză, ecranul de permisiuni | Sonnet, medium | 3.1, 3.2 | |
| 3.5 | Aplicația: stările de vechime, starea „e aproape, uită-te în jur”, împerechere finisată, texte | Sonnet, medium | M2 | |
| 3.6 | Review, `TESTS_DEVICE.md` pentru M3 | Opus, high; orchestrator | toate | |
| 3.7 | `HANDOFF.md`, verificat de un subagent fără context, care încearcă integrarea doar după el | Sonnet, medium | 3.6 | |

Starea „e aproape” apare când distanța e mai mică decât precizia GPS a celor două telefoane; sub acest prag, săgeata arată zgomot.

### După M3 · ce s-a adăugat și în ce stare e

Cerințele noi ale proprietarului (deciziile 35–46 din [DECISIONS.md](DECISIONS.md)) au venit după M3 și nu fac parte din planul de mai sus; istoria planului rămâne neschimbată. Starea la 12 dec 2026: tot ce e marcat „în `main`” are teste automate care trec (762 de teste Swift, 56 ale backend-ului) și compilează pentru iOS. Nimic din tabel nu a fost văzut funcționând pe un telefon, în afară de ce spune [NEXT_STEPS.md](NEXT_STEPS.md) că s-a probat. Lista completă a ce e gata și a ce a rămas, cu dovada fiecărui punct, e acolo.

| Ce | Stare | Detalii |
| --- | --- | --- |
| Hartă ca ecran principal, radar fără internet, linie dreaptă spre prieten (decizii 35, 36) | în `main` | [NEXT_STEPS.md](NEXT_STEPS.md), tabelul „Ce e gata” |
| Backend propriu: releu de pachete, aglomerație, locuri, anunțuri, statistici (decizia 39) | în `main`, în `backend/`; are teste | [backend/README.md](../backend/README.md) |
| Aglomerație: grilă de 50 m, acord separat, oprit implicit (decizii 37, 38) | în `main`, în pachet și în aplicație | [WIRE_FORMAT.md](WIRE_FORMAT.md) secțiunea 10; [HANDOFF.md](HANDOFF.md) pasul 14 |
| Locuri cu nivel de aglomerație (decizia 40) | în `main` | [HANDOFF.md](HANDOFF.md) pasul 16 |
| Anunțuri semnate ale organizatorului, prin Bluetooth (cadru mesh `0x30`) și prin backend (decizia 41) | în `main` | [WIRE_FORMAT.md](WIRE_FORMAT.md) secțiunile 2 și 11; [HANDOFF.md](HANDOFF.md) pasul 15 |
| Modul de organizator, deblocat cu un cod (decizia 42) | în `main` | [HANDOFF.md](HANDOFF.md) pasul 17 |
| Ecranele pentru utilizator: panoul „Persoane”, stratul de aglomerație, locuri, acord, anunțuri | în `main` | [NEXT_STEPS.md](NEXT_STEPS.md), pasul 3 |
| Ecranele pentru organizator: deblocare, panou, locuri, trimiterea unui anunț | în `main` | [NEXT_STEPS.md](NEXT_STEPS.md), pasul 4 |
| Backend găzduit pe o mașină Oracle Cloud, cu Caddy și DuckDNS (decizii 43–45) | pornit; verificat de pe Mac, nu din aplicația de pe telefon | [NEXT_STEPS.md](NEXT_STEPS.md), pasul 6; [backend/README.md](../backend/README.md) |
| Căutare de precizie cu UWB pentru ultimii metri (decizia 46) | în lucru într-o altă sesiune; nu e în `main` | [DECISIONS.md](DECISIONS.md), intrarea 46; [NEXT_STEPS.md](NEXT_STEPS.md) |

Ce nu s-a schimbat față de plan: toată logica stă în pachetul `FriendFinderKit`, aplicația are doar ecrane, iar nicio poziție în clar nu părăsește telefonul, cu singura excepție a celulei de aglomerație de 50 m, cu acord separat.

## 7. Verificare

| Ce | Cum | Unde |
| --- | --- | --- |
| Pachetul se compilează, fără avertismente noi | `swift build` | Mac, acum |
| Teste unitare obligatorii: codare, criptare, dedup și TTL, vechime, punte cu trei noduri; în plus, mărimea maximă a fiecărui tip de cadru | `scripts/test.sh` | Mac, acum |
| Pachetul și aplicația pentru iOS | `xcodebuild`, țintă iOS generică, cu datele de build pe discul extern | Mac, după instalarea Xcode |
| Nostr pe relee reale | test opțional, pornit cu o variabilă de mediu | Mac, la M2 |
| Bluetooth, fundal, state restoration, locație, cameră, notificări | pașii din `TESTS_DEVICE.md`, cu ecranul de diagnostic | telefoanele tale |

Fiecare raport de milestone separă „verificat prin build și teste” de „de verificat pe telefon”.

La testul M2, telefonul care caută are Bluetooth-ul oprit, iar ecranul trebuie să arate sursa „punte”. Altfel poziția poate ajunge direct prin Bluetooth și testul nu dovedește nimic despre punte.

## 8. Riscuri

| Risc | Efect | Ce facem |
| --- | --- | --- |
| Xcode lipsește, iar discul de boot e aproape plin | Nu pot compila aplicația și nu se poate instala pe telefon | Instalezi Xcode pe discul extern. Datele de build le țin pe extern. Fișierele de suport pentru dispozitiv ajung implicit pe boot și cer câțiva GB per versiune de iOS; mutarea lor o facem împreună, cu acordul tău. |
| Proiectul Xcode e scris de mână, fără Xcode | Poate să nu se deschidă la prima încercare | Îl validez cu `xcodebuild` imediat ce există Xcode. Rezervă: creezi proiectul gol din Xcode și eu îl leg la pachet. |
| Extragerea stratului BLE dintr-un obiect de 19.000 de linii | Erori subtile de ordine a apelurilor CoreBluetooth, invizibile în teste | Patru sarcini Opus high, review separat, ordinea apelurilor păstrată ca în Bitchat, ecran de diagnostic. |
| Ramurile `#if os(iOS)` nu se compilează pe Mac fără Xcode | State restoration rămâne necompilat până la Xcode | Țin aceste ramuri mici și le trec explicit la „neverificat”. |
| Două iPhone-uri aflate amândouă în fundal, cu ecranul stins, se descoperă greu sau deloc | Puntea nu lucrează dacă telefonul-punte e blocat și nu avea deja legătura | La testul M2, telefonul-punte are aplicația deschisă. Limita intră în HANDOFF.md. E comportament observat, nedocumentat de Apple. |
| Raza de 20 m cu telefonul în buzunar | Criteriul M1 poate pica din motive fizice | Măsurăm; pragurile sunt valori de pornire, conform DESIGN.md. |
| Releele publice resping tipul de eveniment, limitează ritmul sau ignoră expirarea | M2 nu trece pe internet, sau pozițiile rămân stocate peste 10 minute | Verificare de pe Mac la 2.2; ritm de 20 de secunde; listă de relee configurabilă. |
| Releele publice văd adresa IP a fiecărui telefon care publică sub un `GroupTag` | „Serverul nu află cine e în grup” e adevărat pentru conținut, nu și pentru adrese | Limită a demo-ului pe relee publice; dispare la M5, pe backend-ul Nibiru. Notat în DECISIONS.md. |
| Un cadru cu TTL mic, sosit primul, poate bloca prin deduplicare copia cu TTL mare | Propagare mai scurtă pe unele drumuri | Moștenit din Bitchat. Nu îl corectăm în demo; notat în HANDOFF.md. |
| Personal Team: profilul expiră la 7 zile, cel mult 3 aplicații pe telefon | Aplicația nu mai pornește în ziua demo-ului | Reinstalare cu o zi înainte; notat în TESTS_DEVICE.md. |
| M3 cere cinci iPhone-uri instalate prin cablu | Fiecare are nevoie de Developer Mode (cu repornire) și de încrederea în profil, cu internet | Pașii intră în TESTS_DEVICE.md. Limita de dispozitive a contului gratuit e de verificat înainte de M3. |
| Închiderea forțată a aplicației oprește relansarea prin Bluetooth | Un tester care „curăță” aplicațiile dispare | Notat în pașii de test și în HANDOFF.md. |
| Ceasuri diferite între telefoane | Cadrele cu peste 120 de secunde diferență sunt aruncate | Păstrăm regula din Bitchat; un telefon cu ora setată manual greșit nu va fi văzut. Notat ca limită. |
| Notificarea de ping poate fi amuțită de modul silențios sau de Focus | Prietenul nu simte „Vino la mine” | Notificare cu sunet; limita e notată. Vibrația din cod nu merge din fundal. |

## 9. Ce îmi trebuie de la tine

1. Confirmarea planului.
2. Răspuns la D1–D6.
3. Xcode instalat până la sfârșitul lui M1, în versiunea potrivită cu iOS-ul de pe telefoane.
4. Versiunile de iOS de pe telefoane și câte iPhone-uri vei avea la M3 (criteriul cere cinci).

## 10. Critica planului

Un subagent Opus (efort high) a primit DESIGN.md, planul, constrângerile și codul Bitchat și a căutat ce lipsește, ce e prea mult și unde pică pe telefon. A adus 13 constatări.

### Integrate

| Constatare | Schimbare în plan |
| --- | --- |
| Un telefon blocat care stă pe loc încetează să trimită: iOS oprește actualizările de locație, iar regula de reluare ar fi aruncat retrimiterile cu aceeași oră | Setări de locație explicite; trimitere din temporizator; ora trimiterii separată de ora poziției |
| Pragurile de conectare din Bitchat pot rata ținta de 10 secunde, iar fără „announce” o legătură nouă rămâne mută | Praguri relaxate; trimitere imediată la legătură nouă; ritm de 3 secunde scris în plan |
| `RelayController` singur nu păstrează comportamentul de retransmisie; numărul de vecini vine din „announce” | Sarcina 1.4 rescrie explicit codul din jur; salut de legătură; decizia D6 |
| Piesele BLE „curate” depind și de `BitFoundation`, de jurnal și de `UIApplication`; completarea implicită e de 256 de octeți | Subset din `BitFoundation` în 1.4 și 1.5a; tipuri fără completare; test de mărime |
| State restoration cere crearea managerilor la lansare; Keychain-ul supraviețuiește ștergerii aplicației | Creare din `AppDelegate`; un singur element de Keychain, șters la reinstalare |
| Testul M2 poate trece fără punte | Bluetooth oprit pe telefonul care caută; sursa „punte” pe ecran |
| Logistica dispozitivelor: cinci telefoane, Developer Mode, disc | Riscuri și cereri noi în secțiunile 8 și 9 |
| Un `AsyncStream` dă fiecare valoare unui singur cititor | Flux nou la fiecare acces, pornit cu valoarea curentă |
| Reluarea ținută per membru ar fi aruncat un ping trimis în aceeași secundă cu o poziție; antetul nu era autentificat | Reluare per membru și tip; limită pentru ore din viitor; antetul intră în datele autentificate |
| Releele văd adresele IP; expirarea nu e respectată peste tot; ritmul de publicare poate fi limitat | Riscuri noi; ritm de 20 de secunde; „am internet” decis după publicări reușite |
| Sarcina 1.5 era prea mare; lipsea specificația pe octeți, ceasul controlat, ecranul de diagnostic | 1.5 împărțită în patru; `WIRE_FORMAT.md`; `Clock`; sarcina 1.9; 1.7 urcată la Opus high |
| Lipseau din M3: permisiunea de notificări, butonul de ping, comutatorul de pauză, starea „e aproape”; profilul trimis prea rar | Sarcinile 3.3–3.5; profil la fiecare legătură nouă |
| Trei abateri de la instrucțiuni nu erau cerute spre aprobare | Deciziile D1 (ținta separată), D5 și D6 |

### Respinse

| Propunere | De ce nu |
| --- | --- |
| Țintă separată `FriendFinderKitTesting` pentru transporturile false | Ar fi a patra țintă, iar instrucțiunea cere două. Falsurile stau în ținta de teste și nu ajung în aplicația gazdă. |
| Vecinii numărați după expeditorii cadrelor cu TTL întreg | Salutul de legătură dă același număr mai simplu și e mai aproape de ce face Bitchat. |
| Rularea rolului periferic dintr-un utilitar macOS, verificat cu LightBlue, înainte de Xcode | Un utilitar de linie de comandă are probleme cu permisiunea de Bluetooth pe macOS, iar Xcode vine oricum înainte de testul M1. Rămâne rezervă dacă instalarea întârzie. |
| Corectarea deduplicării ca să țină cont de TTL | Ar schimba retransmisia din Bitchat, pe care instrucțiunea o cere neschimbată. Notat ca limită. |
