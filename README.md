# Find Me, Please!: SDK-ul care aduce oamenii la locul potrivit

Find Me, Please! (pe scurt FindMe) e un SDK gândit să stea în aplicația oficială a unui festival. Participanții își găsesc prietenii pe hartă și fără semnal: poziția circulă criptat prin Bluetooth, din telefon în telefon, și pe internet când există semnal. Organizatorul vede festivalul în numere, niciodată persoane: unde e aglomerat, ce oferte ajung la cei care trec pe lângă un stand, ce raport primește sponsorul. La final, fiecare participant primește un recap pe care îl pune la story.

În demo, aceleași ecrane apar în două teme: NIBIRU și Beach, Please!. Toată logica stă într-un pachet Swift (`FriendFinderKit`), iar aplicația e doar interfață.

Echipa 5GANG: Barbu Mihai, Petreus David-Mihai, Stanciu Minola, Tudorescu Ioan-Daniel, Zotolea Mihai-Alexandru. Hackstage, București, 12–13 decembrie 2026.

## Ce predăm (Hackstage)

Toate cele trei fișiere sunt în rădăcina depozitului.

| Ce | Fișier | Unde |
| --- | --- | --- |
| Prezentarea (PDF, 14 slide-uri) | `FindMePlease-presentation.pdf` | rădăcina depozitului |
| Filmul de prezentare (MP4, 3:09, 1080p, 60 de cadre pe secundă) | `FindMePlease-film.mp4` | rădăcina depozitului |
| Demo live al aplicației (MP4, 1:38, înregistrare din simulatorul iOS, date demonstrative, fără sunet) | `FindMePlease-live-demo.mp4` | rădăcina depozitului |
| Istoricul conversației cu AI-ul (prompturile) | `AI_CONVERSATION.md` | rădăcina depozitului |
| Istoricul primei discuții de idee cu Claude (claude.ai, 11 dec 2026: 15 întrebări și răspunsurile) | `AI_CONVERSATION_CLAUDE_AI.md` | rădăcina depozitului |

- Prezentarea urmează aceeași ordine ca filmul.
- `AI_CONVERSATION.md` e exportul sesiunilor de Claude Code (extensia din VS Code) în care a fost construit proiectul, pe Mac-ul echipei. Conține fiecare mesaj scris de echipă, fiecare răspuns al asistentului și câte un rând pentru fiecare unealtă folosită. Cheile, codul de organizator, adresele de e-mail și identificatorii de dispozitiv au fost scoase cu un script înainte de publicare.
- Cifrele organizatorului din demo sunt simulate și marcate ca atare. Coada virtuală, comanda cu ridicare și alertele pe reguli rulează în aplicație ca fluxuri demonstrative, fără un sistem real de partener în spate.
- Fotografiile de festival din recap aparțin festivalurilor și nu sunt în depozit; fără ele, cardurile folosesc un model desenat.

## Ce e în depozit

| Folder | Ce conține |
| --- | --- |
| `FriendFinderKit/` | Pachetul Swift: Bluetooth, criptare de grup, mesh, internet, punte, aglomerație. Fără ecrane. |
| `FriendFinderDemo/` | Aplicația SwiftUI. Folosește doar interfața publică a pachetului. |
| `backend/` | Serverul nostru (Node, fără dependențe): releu de pachete criptate și numărare anonimă de aglomerație. |
| `Tools/ffnode/` | Nod de test pentru Mac: rulează motorul real, ca al doilea „telefon”. |
| `Tools/regie/` | Regie: panoul organizatorului pe Mac (hartă live, campanii, anunțuri), cu date demonstrative. |
| `scripts/` | `test.sh` rulează testele pachetului. |
| `docs/` | Design, plan, decizii, format pe fir, ghid de integrare, ce a rămas de făcut. |

## De ce ai nevoie

- Un Mac cu **Xcode 26** sau mai nou (proiectul a fost construit cu Xcode 26.4.1 și verificat cu 27.2) și platforma iOS instalată din Xcode > Settings > Components. Pentru capturi de ecran fără telefon e nevoie și de un simulator iOS, din același loc.
- **Node 20** sau mai nou, pentru backend.
- Un iPhone cu **iOS 17** sau mai nou și un cablu de date. Bluetooth-ul nu merge în simulator.
- Un Apple ID. Cel gratuit ajunge.

## Instalare

### 1. Clonează

```sh
git clone https://github.com/Mihaibbb/findme-please.git
cd findme-please
```

Tot lucrul e pe ramura `main`. Ramurile `m1-bluetooth-direct`, `m2-internet-bridge` și `m3-demo` marchează sfârșitul fiecărui milestone.

### 2. Rulează testele pachetului

```sh
scripts/test.sh
```

Trebuie să treacă toate. Durează un minut sau două la prima rulare, fiindcă se compilează și biblioteca de criptografie pentru Nostr.

### 3. Rulează testele backend-ului

```sh
cd backend && npm test && cd ..
```

Backend-ul nu are dependențe, deci nu există pas de `npm install`.

### 4. Pregătește semnarea aplicației

```sh
cp FriendFinderDemo/Config/Local.xcconfig.example FriendFinderDemo/Config/Local.xcconfig
```

Deschide `Local.xcconfig` și pune la `DEVELOPMENT_TEAM` identificatorul echipei tale. Îl găsești în Xcode > Settings > Apple Accounts > Apple ID-ul tău.

Un identificator de aplicație poate aparține unei singure echipe. Cel implicit, `app.findme.FriendFinderDemo`, e deja folosit de echipa care a pornit proiectul. Scoate comentariul de pe rândul `PRODUCT_BUNDLE_IDENTIFIER` din `Local.xcconfig` și pune un nume al tău. Extensia pentru Dynamic Island (`FriendFinderWidgets`) primește același nume cu `.widgets` la sfârșit, deci nu mai ai nimic de schimbat pentru ea; detalii în [NEXT_STEPS.md](docs/NEXT_STEPS.md).

### 5. Construiește și instalează pe telefon

1. Deschide `FriendFinderDemo/FriendFinderDemo.xcodeproj` în Xcode.
2. Conectează iPhone-ul prin cablu, deblochează-l și apasă **Trust**.
3. Pe telefon: Settings > Privacy & Security > **Developer Mode** > pornit. Telefonul repornește.
4. În Xcode alege telefonul ca destinație și apasă **Run**.
5. La prima pornire iOS refuză un dezvoltator necunoscut. Pe telefon: Settings > General > VPN & Device Management > profilul tău > **Trust**.
6. În aplicație acceptă Bluetooth, locația și notificările.

Cu un Apple ID gratuit, aplicația expiră după 7 zile și trebuie reinstalată.

Verificare din linia de comandă, fără telefon și fără semnare:

```sh
cd FriendFinderDemo
xcodebuild -project FriendFinderDemo.xcodeproj -scheme FriendFinderDemo \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

### 6. Testează cu un singur telefon, folosind Mac-ul ca al doilea nod

```sh
cd Tools/ffnode
swift build
swift run ffnode run --name Mac --create
```

Nodul afișează o invitație care începe cu `ffk1:`. La prima rulare macOS cere acces la Bluetooth pentru terminal. Pentru a intra cu telefonul în același grup fără să scanezi un cod, pornește aplicația din Xcode cu argumentele de lansare `-FFAutoJoin <invitația> -FFAutoStart YES` (Product > Scheme > Edit Scheme > Arguments). Detalii în `Tools/ffnode/README.md`.

Invitația conține cheia grupului. Folosește doar grupuri de test.

### 7. Pornește backend-ul (opțional)

```sh
cd backend
FF_MIN_COUNT=1 node server.js
```

Ascultă pe portul 8787; `curl -s localhost:8787/healthz` răspunde `{"ok":true}`. `backend/README.md` descrie rutele, variabilele de mediu și rularea cu Docker.

Pentru demo există un backend găzduit, descris în `docs/NEXT_STEPS.md`, pasul 6. Ca aplicația să-l folosească, pune adresa și cheia lui în `Local.xcconfig` (`FF_BACKEND_URL`, `FF_BACKEND_KEY`).

## De unde citești mai departe

| Document | Pentru ce |
| --- | --- |
| `docs/NEXT_STEPS.md` | Ce e gata, ce a rămas de făcut și problemele deschise. **Începe de aici.** |
| `docs/DECISIONS.md` | Fiecare decizie, cu ce s-a respins și de ce. Intrările 35–43 sunt cerințele cele mai noi. |
| `docs/DESIGN.md` | Planul inițial de design al proprietarului. |
| `docs/PLAN.md` | Planul de execuție pentru M1–M3. |
| `docs/WIRE_FORMAT.md` | Formatul pe fir, pe octeți. |
| `docs/HANDOFF.md` | Cum se integrează pachetul în altă aplicație. |
| `docs/TESTS_DEVICE.md` | Pașii de test pe telefoane. |
| `docs/THIRD_PARTY.md` | Codul preluat și licențele lui. |

## Reguli ale proiectului

- Cod, identificatori și mesaje de commit în engleză. Textele din aplicație și documentele în română.
- Nicio dependență nouă fără acordul proprietarului.
- Aplicația nu conține logică de transport, criptare, locație sau Bluetooth. Acestea stau în pachet.
- Nicio poziție în clar nu părăsește telefonul. Singura excepție e celula de aglomerație de 50 m, cu acordul separat al utilizatorului (decizia 37).
- Nimic nu se copiază din `bitchat-android` (GPLv3).

## Cod preluat

Stratul Bluetooth și piesele Nostr pornesc din [Bitchat pentru iOS](https://github.com/permissionlesstech/bitchat) (Unlicense). Biblioteca `libsecp256k1` (MIT) e inclusă ca sursă, folosită doar de transportul Nostr. Lista completă e în `docs/THIRD_PARTY.md`.

Pentru a compara cu originalul:

```sh
git clone https://github.com/permissionlesstech/bitchat.git .reference/bitchat
git -C .reference/bitchat checkout 669d5ea1fa0ca559850b9450a91368a99fb406e9
```

Folderul `.reference/` e ignorat de Git.
