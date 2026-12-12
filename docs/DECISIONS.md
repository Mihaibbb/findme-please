# Jurnal de decizii

Fiecare intrare: ce am ales, ce am respins, de ce. Cele mai noi sunt jos.

## 12 dec 2026 · Faza de plan

Planul complet e în [PLAN.md](PLAN.md). Deciziile D1–D6 au fost confirmate de proprietarul proiectului pe 12 dec 2026.

| # | Decizie | Respins | Motiv |
| --- | --- | --- | --- |
| 1 | Repo Git propriu în `findme-please/`. | Lucrul în repo-ul părinte `Projects`. | Ramurile pe milestone nu trebuie să atingă celelalte proiecte. |
| 2 | Punct de pornire: Bitchat iOS, commit `669d5ea` (11 dec 2026), Unlicense. Clona stă în `.reference/`, în afara Git-ului. | — | Licența verificată la clonare. |
| 3 | D1: `libsecp256k1` (MIT) vendorizat, într-o țintă folosită doar de `FriendFinderNostr`. | Dependență la distanță; implementare proprie de Schnorr. | Nostr cere Schnorr pe secp256k1, iar CryptoKit nu îl are. Aplicația gazdă nu leagă această țintă. |
| 4 | D2: adăugiri la interfața publică: `me`, `events`, `status`, `diagnostics`, `leaveGroup`, `currentInvite`, `setDisplayName`, câmpuri noi în `FriendState`, `FriendFinderConfiguration`. | Citirea CoreLocation direct din aplicație. | Aplicația trebuie să rămână fără logică. `setDisplayName` s-a adăugat fiindcă obiectul se creează la lansare, înainte ca numele să fie cunoscut. |
| 5 | Fiecare acces la un flux public întoarce un flux nou, pornit cu valoarea curentă. | Un singur `AsyncStream` partajat. | Un `AsyncStream` dă fiecare valoare unui singur cititor. |
| 6 | D3: QR minimal în M1. | Cheie de test scrisă în cod. | Evită cod de aruncat și testează devreme drumul real de împerechere. |
| 7 | D4: identificatorul aplicației `app.findme.FriendFinderDemo`. | — | Un singur identificator pe tot parcursul. |
| 8 | D5: din Nostr păstrăm evenimentul, semnarea, tipurile de fir, adaptorul WebSocket, politica de reconectare. Managerul de relee e nou. | Preluarea `NostrRelayManager`. | E legat de Tor în 22 de locuri și de favorite, locație, follows. |
| 9 | D6: `RelayController` copiat neschimbat; codul din jurul lui rescris. Orice cadru bine format e retransmis, cu limită de ritm pe legătură. | Păstrarea semnăturilor și a identităților din Bitchat. | Un telefon din afara grupului nu poate verifica un cadru criptat cu cheia grupului. |
| 10 | Salut de legătură (`hello`) în locul pachetului „announce”. | Vecini numărați după expeditorii cadrelor cu TTL întreg; lipsa oricărui salut. | Regula de retransmisie are nevoie de numărul de vecini. Salutul nu poartă nume sau chei. |
| 11 | Fără fragmentare și fără completare. Cadru de cel mult 180 de octeți. | Fragmentarea din Bitchat. | Cel mai mare cadru are 102 octeți. |
| 12 | Antetul, fără TTL, și `GroupTag` intră în datele autentificate. Ora trimiterii stă în antet, ora poziției în blocul criptat. | O singură oră, în bloc. | Un telefon care stă pe loc trebuie să poată trimite cadre noi cu aceeași poziție; un antet rescris nu trebuie să treacă. |
| 13 | Reluare ținută per membru și tip. | Per membru. | Un ping trimis odată cu o poziție nu trebuie aruncat. |
| 14 | `GroupTag` fix pe durata grupului. | Rotire pe oră. | Simplitate în demo. Limita: cadrele aceluiași grup pot fi legate între ele de un observator. Vezi LATER.md. |
| 15 | Puntea urcă doar spre internet. | Puntea în ambele sensuri. | Domeniul demo-ului. Vezi LATER.md. |
| 16 | Locație: „When In Use”, apoi „Always”; actualizări în fundal, fără pauză automată. | Doar „When In Use”. | După o relansare din fundal, doar „Always” poate reporni locația. |
| 17 | Managerii Bluetooth se creează la lansare, din `AppDelegate`, dacă există grup și permisiune. | Creare în `start()`. | State restoration cere ca managerii să existe imediat după relansare. |
| 18 | Starea grupului într-un singur element de Keychain, cu acces după prima deblocare; șters la prima pornire după reinstalare. | UserDefaults plus Keychain. | Stare coerentă și citibilă cu telefonul blocat. |
| 19 | Pachetul importă UIKit doar pentru baterie și trecerea în fundal, în spatele unui protocol. | Aplicația gazdă anunță starea. | Mai puține obligații pentru integrare. „Fără UI” înseamnă „fără ecrane”. |
| 20 | Pragurile de conectare din Bitchat se relaxează pentru demo, într-un singur loc. | Valorile originale. | La 20 m prin corp, valorile originale pot rata ținta de 10 secunde. |
| 21 | Notificarea locală stă în aplicație. | În pachet. | Aplicația gazdă are propriul sistem de notificări. |
| 22 | Falsurile de test stau în ținta de teste. | Țintă `FriendFinderKitTesting`. | Mai puține ținte; nu ajung în aplicația gazdă. |
| 23 | Swift 5 ca mod de limbaj, cu verificare strictă de concurență. Teste cu Swift Testing. | Swift 6. | La fel ca Bitchat, ca fișierele preluate să se compileze cu modificări minime. |
| 24 | `WIRE_FORMAT.md` e în engleză; restul documentelor în română. | — | Specificația e citită de subagenți și, mai târziu, de echipa Android. |

### Limite cunoscute, acceptate în demo

- Releele Nostr publice văd adresa IP a telefoanelor care publică sub un `GroupTag`. Conținutul rămâne necitibil. Dispare la M5.
- Unele relee nu respectă expirarea; un pachet poate rămâne stocat peste 10 minute.
- Un cadru cu TTL mic, sosit primul, poate bloca prin deduplicare copia cu TTL mare. Moștenit din Bitchat.
- Un telefon cu ceasul greșit cu peste 120 de secunde nu e văzut.
