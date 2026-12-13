# Ce e gata și ce a rămas

Stare la 13 dec 2026. Scris pentru cine preia proiectul fără să fi văzut cum s-a ajuns aici.

Citește întâi [README.md](../README.md) pentru instalare, apoi [DECISIONS.md](DECISIONS.md): intrările 35–46 sunt cerințele cele mai noi ale proprietarului și au întâietate față de DESIGN.md.

## Cine lucrează la ce acum

Două sesiuni lucrează în paralel din 12 dec 2026 seara. Ca să nu se calce:

| Pas din „Ce a rămas” | Cine | Stare |
| --- | --- | --- |
| 1. Aglomerația în motor, backend-ul în aplicație | sesiunea inițială | gata, în `main` |
| 2. Anunțurile și locurile în motor și în interfața publică | sesiunea inițială | în `main` din 12 dec 2026 seara: cadru mesh `0x30`, verificarea semnăturii, răspândire prin Bluetooth și prin backend, locuri, mod organizator; verificarea independentă e în curs. A doua sesiune a comparat ramura ei `step2-announcements-places` cu `main`: ramura rămâne locală și nu se unește; doi revizori independenți au găsit în varianta din `main` defecte reproduse cu teste (notificarea revine după relansare, anunțul expirat rămâne afișat cu partajarea oprită, deblocarea făcută cu Keychain-ul necitibil se pierde, codul stocat e șters de un build fără cheie, evenimente pierdute la rafală), reparate pe ramura `step2-engine-fixes`, în `main` (pull request-ul #4). Runda 6 de motor (valabilitatea anunțului, retrimiterea anunțurilor păstrate, direcția telefonului, testul de relansare al organizatorului și fișierul de stare al `ffnode`) e unită în `task/integ` |
| 3. Ecranele pentru utilizator | sesiunea inițială | în `main`: panoul „Persoane”, strat de aglomerație, locuri, acord, anunțuri. Runda 6 (busola urmează telefonul, numele nu se mai suprapun peste punctul propriu, reparațiile din review) e unită în ramura `task/integ`, în drum spre `main`; neprobat pe telefon |
| 4. Ecranele pentru organizator | sesiunea inițială | în `main`: deblocare, panou, locuri, trimiterea unui anunț. Runda 6 (ecranele spun cinstit ce se întâmplă fără internet, cu reîncercare și cu notă despre Bluetooth) e unită în `task/integ`; neprobat pe telefon |
| 5. Problemele deschise | sesiunea inițială; din 17:15 și a doua sesiune | cele două rânduri de motor sunt în `main` (commit `3492271`); reparațiile hărții ale sesiunii a doua se mută peste ecranele noi pe ramura `step5-map-fixes-v2` și vin ca pull request |
| 5a. Planul sălii HALO Events Center (decizia 53) | altă sesiune | unit în `task/integ`: clădirea pe hartă, pe radar și în 3D; neprobat pe telefon; amplasarea sălilor în clădire e o estimare |
| 5b. Căutare de precizie cu UWB pentru ultimii metri (decizii 46, 59 și 60) | sesiunea inițială | unită în `task/integ2`: nucleul, motorul (cadru `0x13`, `ttl` 2, doar Bluetooth, răspuns doar pentru un prieten din grup, în prim-plan și fără pauză, cu limite de ritm; `startPrecisionFinding`, `stopPrecisionFinding`, `precision`, `isPrecisionSupported`, `requestPrecisionPermission`; la ieșirea din grup prietenul primește un stop) și aplicația (busola cu „căutare precisă”, țintă automată cu histerezis, distanță precisă pe hartă, în listă și pe card, ticăituri tot mai dese, „Ești lângă …”); `ffnode` rămâne cu `UnsupportedRanging`; nimic încercat între două telefoane cu UWB |
| 5c. Punctul „Ne vedem aici” (decizii 52, 57 și 60) | sesiunea inițială | unit în `task/integ2`: motorul îl trimite, îl primește (Bluetooth și internet), îl salvează și îl publică; steagul pe hartă și pe radar, rândul din „Prieteni”, cardul, busola și fereastra cu numele (pe lung-apăsare pe hartă sau din „Prieteni”); `ffnode` nu îl folosește; neprobat pe telefoane |
| 5d. „Te caută” și „a văzut” (decizii 58 și 60) | sesiunea inițială | unit în `task/integ2`: motorul trimite și primește cadrul `0x15`; ecranele (linia de pe card, bannerul „Arată-mi / Am văzut”, notificarea, comutatorul din „Profil”); neprobat pe telefoane |
| 5e. Căutarea pe ecranul blocat și în Dynamic Island (decizia 61) | sesiunea inițială | unită în `task/integ2`: ținta `FriendFinderWidgets`; activitatea pornește pentru prietenul ales (selecție sau busolă), nu pentru ținta automată UWB, și arată distanța și direcția UWB cât timp sunt proaspete; neprobată pe telefon; extensia are nevoie de un al doilea identificator (vezi secțiunea „Extensia pentru Dynamic Island”) |
| 5f. Intrarea în grup prin apropiere (deciziile 62 și 71) | sesiunea inițială | unit în `task/final`: nucleul (codec și mașina de stări, cu bugetul de reîncercări și ieșirea din bucla de repornire reparate), interfața publică, stubs în motor, repetiția din demo cu două sesiuni reale și ecranele (decizia 71); motorul nu trimite încă cadrul `0x20`, deci `pairingAvailable` e fals; cel mult două ghiciri pe sesiune față de un atacator la mijloc; neprobat pe telefoane (pașii de legare sunt în „5f” mai jos) |
| 5g. Patru file și Liquid Glass (deciziile 63 și 64) | sesiunea a doua | unite în `task/integ2`: Hartă, Prieteni, Anunțuri, Profil; rândurile vechiului meniu „…” sunt mutate pe pagina potrivită; neprobate pe telefon |
| 5h. Poziții netezite pe hartă | proprietarul | unite în `task/integ2`: poziția prietenilor și a mea se ține pe loc în interiorul erorii GPS, sare mai greu și alunecă; discul unui prieten apropiat se mută cât să nu stea sub punctul meu, cel mult 12 puncte pe ecran (decizia 68) |
| 5i. Aglomerația ca iconițe cu oameni, filtre și sortare pentru locuri (decizia 67) | proprietarul | unite în `task/integ3`: un ecuson pe hotspot, unit la zoom mic (cel mult 40, la 38 de puncte unul de altul), la fel pe radar, legendă cu aceleași iconițe; ecusoanele nu acoperă niciodată un disc, un pin, steagul sau punctul meu; cererea de aglomerație cuprinde toată sala; ecranul QR ține minte toate codurile tratate; neprobat pe telefon |
| 6. Găzduirea backend-ului | cine a preluat | gata: `https://findme-nibiru.duckdns.org`, pe mașina Oracle Cloud; verificat din afară pe 12 dec 2026 |
| 7. Documente de adus la zi | cine a preluat | `HANDOFF.md`, `PLAN.md` și acest document: aduse la zi pe ramura `step7-docs`, ca pull request; `TESTS_DEVICE.md`: în pull request-ul #1 |
| 8. Teste cu mai multe telefoane | cine a preluat, cu proprietarul | pașii de test 7–24 sunt scriși, în pull request-ul #1; niciunul nu a fost executat; testele le face proprietarul |

**Atenție, suprapunere:** pe 12 dec 2026, la 17:12, proprietarul i-a cerut și sesiunii a doua („cine a preluat”) să lucreze la tot ce poate, inclusiv la pașii 2–5. Din 12 dec 2026, ora 17:20, la cererea proprietarului, a doua sesiune nu mai urcă nimic direct în `main`: tot ce face vine pe o ramură separată, cu pull request, iar proprietarul unește. O variantă mai veche a acestui paragraf spunea că ramurile `step2-announcements-places` și `step5-map-fixes` sunt urcate pe GitHub; nu au fost niciodată urcate. Sesiunea inițială: înainte să repari ceva din pașii 2–5, uită-te la pull request-urile deschise (`gh pr list`), ca să nu facem același lucru de două ori.

Cine a preluat: nu începe pașii 2–5 cât timp tabelul îi arată „în lucru”. Fă `git pull` înainte de fiecare pas; tabelul se actualizează la fiecare push al sesiunii inițiale. Dacă un pas rămâne „în lucru” fără commit-uri noi în `main` mai mult de câteva ore, întreabă proprietarul înainte să-l preiei.

Ce poți face imediat, fără să atingi codul la care se lucrează:

- Instalarea din README pe Mac-ul tău și pe telefonul tău.
- Pasul 6 e făcut, vezi secțiunea lui mai jos. Cheia API și cheia publică de organizator pentru `Local.xcconfig` nu sunt în depozit: cere-le celui care a instalat backend-ul.
- Pasul 8: cu două iPhone-uri, testele din `TESTS_DEVICE.md` pentru M1. Cu trei, puntea: un telefon în mod avion cu Bluetooth pornit, al doilea cu semnal lângă el, al treilea departe, cu Bluetooth oprit; al treilea trebuie să-l vadă pe primul cu sursa „prin alt telefon”.
- Scrie în `TESTS_DEVICE.md` pașii pentru internet, punte și „Vino la mine”, pe modelul celor pentru M1.

## Ce s-a unit în noaptea de 12 spre 13 dec 2026 (rundele 3a–3d)

Totul e în `main` (commit `51a3863`) și instalat pe telefonul de demo la 05:51. Deciziile sunt 112–135 în [DECISIONS.md](DECISIONS.md); pașii de probă pe telefon sunt testele 26–28 din [TESTS_DEVICE.md](TESTS_DEVICE.md).

| Ce | Unde în cod | Văzut rulând |
| --- | --- | --- |
| Două teme: NIBIRU (negru, alb, un roz) și Beach, Please! (negru, verde neon); `-FFTheme nibiru\|beachplease\|standard` | `Sources/Theme/BrandTheme.swift`, `Sources/Shell/` | pe simulator, în capturi |
| Fonturi și roluri de text (Montserrat) | `Sources/Components/Typography.swift`, `Sources/Fonts/` | pe simulator |
| Recap în șapte carduri, cu fotografiile festivalului, „Pune la story” (Instagram Stories) și „Alte aplicații”; cardul „Recap-ul tău e gata” pe Acasă; notificare locală | `Sources/Shell/Wrapped/`, `Sources/App/RecapNotice.swift` | cardurile, pe simulator; drumul spre Instagram și notificarea, niciodată |
| Oferte de sponsor către cei din apropierea standului, cu eticheta „Reclamă · partener” | `Sources/Components/OfferViews.swift`, formularul organizatorului | pe simulator, cu date demonstrative |
| Coadă virtuală („Ține-mi locul la coadă”) | `Sources/Features/Queue/` | pe simulator; simulată pe telefon, fără sistem de partener |
| Comandă cu ridicare, cu cod | `Sources/Features/Pickup/` | pe simulator; simulată pe telefon |
| Alerte pe reguli pentru organizator (cardul „ACUM”) | `Sources/Organizer/Regie/Alerts/` | pe simulator, cu date demonstrative |
| Regie pe telefon pentru organizator, harta live cu puncte, Trafic, Raport sponsor | `Sources/Organizer/Regie/`, `Sources/Organizer/CrowdMap/`, `Sources/Organizer/Traffic/` | pe simulator; valul de căutare doar la capăt, nu în mișcare |
| Cardul pentru numele punctului de întâlnire, refăcut | `Sources/Components/FFTextField.swift` și ecranul hărții | pe simulator; atingerile, niciodată |
| Bara festivalului nu mai acoperă comenzile hărții (butonul QR) | `Sources/Shell/FindMeRootView.swift` | pe simulator, în ambele teme |
| Regie pe Mac, șlefuită | `Tools/regie/` | construită, 33 de teste; o captură a paginii Live |

Ce nu a fost văzut de nimeni și trebuie probat cu mâna pe telefon:

- „Pune la story” cu Instagram instalat și fără; identificatorul `FF_INSTAGRAM_APP_ID` din `Local.xcconfig` e gol până primești unul de la Meta, iar fără el se deschide foaia de partajare a sistemului.
- Notificările reale: recap, „e rândul tău” la coadă, „comanda e gata”.
- Atingerile din cardul punctului de întâlnire (sugestiile, închiderea tastaturii) și butonul QR.
- Valul de pe harta de rețea a organizatorului, în mișcare, și cât de fluent e cu 28.000 de puncte.
- Orice pe Bluetooth între două telefoane, cu ecranele noi.

Ce s-a schimbat în motor: fereastra de liniște a filtrului de direcție e 1,0 s (era 0,8 s), iar `scripts/test-heading.sh` folosește zgomot cu sămânță fixă (decizia 134). Fotografiile de festival nu sunt în depozit: stau în `Sources/Shell/Wrapped/FestivalPhotos/`, ignorat de Git; fără ele cardurile desenează un model.

## Ce s-a unit în runda de demo (pull request-urile #9–#18)

Ramura de lucru a rundei e `demo/nibiru-sdk`, tăiată din `task/final`: tot ce urmează s-a unit în ea, nu în `main`. Pull request-urile colegului au fost unite cu acordul proprietarului, în forma de mai jos (nu cum au venit; motivele sunt în DECISIONS). Niciunul nu e încercat pe telefon.

| Pull request | Forma în care s-a unit |
| --- | --- |
| #9 limita de ritm pe adresă | doar o parte: limita pe adresă urcă la 130 pe secundă (rafală 400), cu găleata pe (adresă, tag) pentru pachete; limitele din pull request (300 pe secundă, găleată pe tag singur) respinse (decizia 72) |
| #10 pagina Program și vibrația | portat peste navigarea cu patru file: pagina Program e în fila Anunțuri; un singur ajutor pentru haptics |
| #11 anunțuri gata făcute și compunerea schimbării de program | portat peste aceeași navigare, în „Mod organizator”; schimbarea de program e un anunț semnat (WIRE_FORMAT secțiunea 18) |
| #12 un pachet o singură dată pe grup | unit cu reparații la backend: cheia de căutare ca text scurt, înlocuirea copiei unei punți, comparația octeților înainte de înlocuire (decizia 73) |
| #13 Drop Sync (marcat „[necompilat]”) | revizuit și verificat pe `task/drop-sync`, apoi unit cu un merge: trei probleme majore din review reparate (cheile de conținut ale drop-urilor, rundele de ceas mărginite, prioritatea drop-urilor organizatorului), deciziile 70–78 de acolo au devenit **74–82**, secțiunea de format 14 a devenit **19** în WIRE_FORMAT, cadrele `0x31`, `0x32`, `0x33` alături de `0x13`, `0x14`, `0x15`, `0x20`, `0x30`; comutatoarele sunt în „Profil”, ecranul organizatorului sub „Mod organizator”; `DemoFriendFinder` îl simulează pe loc (decizia 85); neprobat pe telefoane (vezi DROP_SYNC.md) |
| #14 Regie, panoul pentru Mac | merge real, neschimbat |
| #15 tema de brand (marcat „[necompilat]”) | merge real, apoi completat: `onPrimary` pe temă (contrast WCAG), tema `.nibiru` activă, toate locurile de brand trecute prin `BrandTheme.active` (decizia 83), regula butoanelor (decizia 84); codurile hex rămân aproximative până trimite proprietarul codurile reale |
| #16 trimitere prin Bluetooth la 6 s în repaus | **nu s-a unit**: așteaptă răspunsul proprietarului (un prieten care stă pe loc s-ar reîmprospăta de două ori mai rar, împotriva țintei „fluid” a demo-ului) |
| #17 Regie, design nou | merge real, neschimbat |
| #18 Regie, Liquid Glass pe fiecare control | merge real, neschimbat |

Numerele de pe ramura rundei (nivelul 1, 13 dec 2026): `scripts/test.sh` 1294 de teste în 141 de suite, de două ori din scratch curat, fără avertismente de pachet; `npm test` în `backend/` 95 de teste; `swift build` în `Tools/ffnode` și `Tools/regie`, `swift test` în `Tools/regie`; build iOS fără semnare. Cele de mai sus (1186, 65) sunt numerele mai vechi ale ramurii `task/integ2`.

## Pe scurt

În tot documentul, dovada are trei niveluri, ținute separat:

1. **Verificat prin build și teste automate.** `scripts/test.sh` (1186 teste Swift: 1117 pentru `FriendFinderKit`, 36 pentru Nostr, 33 pentru `FriendFinderHTTP`), `npm test` în `backend/` (65 de teste) și `xcodebuild` pentru iOS fără semnare (aplicația demo se construiește). Toate trei rulate pe ramura `task/integ2` (`task/integ` plus precizia UWB, punctul „Ne vedem aici”, „te caută”, harta nouă, Live Activity, nucleul împerecherii, netezirea pozițiilor și cele patru file) pe 12 dec 2026, plus `scripts/venue-smoke.sh` (PASS) și `swift build` în `Tools/ffnode`; pe `main` singur numerele erau 762 și 65. Semnalul Bluetooth ca distanță și poziția împrumutată (DECISIONS 65 și 66) sunt în motor și în aplicație, cu teste automate; nimic măsurat pe telefoane (vezi mai jos, secțiunea 8).
2. **Verificat pe un telefon, cu nodul de pe Mac.** Un iPhone 15 Pro și `ffnode`, pe 12 dec 2026; măsurătorile sunt în secțiunea „Ce s-a măsurat pe hardware”.
3. **Neverificat.** Orice nu e în primele două.

Starea:

- **Nivelul 2 (pe telefon, cu nodul de pe Mac):** găsirea prietenilor prin Bluetooth, prin internet și prin punte; „Vino la mine”; pauza.
- **Nivelul 1 (build și teste), în `main`, nevăzut pe telefon:** aglomerația, locurile, anunțurile semnate (mesh `0x30` și backend), modul de organizator, ecranele pentru utilizator (panoul „Persoane”, stratul de aglomerație, locuri, acord, anunțuri) și ecranele pentru organizator (deblocare, panou, locuri, trimiterea unui anunț). Harta și radarul au în plus capturi din simulator.
- **Nivelul 3 (neverificat):** orice dintre cele de la nivelul 1 pe un telefon; aplicația de pe telefon vorbind cu backend-ul găzduit; un anunț care ajunge la un telefon aflat la două salturi de organizator; precizia de ultimii metri cu UWB (decizia 46) și punctul „Ne vedem aici” (decizia 52): nucleele sunt în `main`, dar NU sunt legate de motor sau de aplicație, nici încercate pe telefoane; reîmprospătarea pozițiilor la cel mult 15 s (decizia 54) pe calea de internet, măsurată doar cu teste automate, nu pe telefoane.
- **Nescris:** raportarea aglomerației prin Bluetooth, pentru locurile fără semnal ([LATER.md](LATER.md)); legarea împerecherii prin apropiere în motor și în aplicație.

Backend-ul găzduit a fost încercat doar de pe Mac (`curl` și două noduri `ffnode`); vezi pasul 6.

Totul e pe ramura `main`. Ramurile `m1-bluetooth-direct`, `m2-internet-bridge` și `m3-demo` marchează sfârșitul fiecărui milestone.

## Ce e gata

Coloana „Dovadă” folosește cele trei niveluri de mai sus.

| Zonă | Stare | Dovadă |
| --- | --- | --- |
| Mesh Bluetooth, ambele roluri, state restoration | în cod | nivelul 1: teste automate; nivelul 2: legătură reală Mac ↔ iPhone |
| Criptare de grup, invitație prin QR | în cod | nivelul 1: teste, inclusiv vectori calculați independent |
| Internet prin relee Nostr | în cod | nivelul 2: probat pe relee reale, cu iPhone-ul și nodul de pe Mac |
| Punte Bluetooth → internet | în cod | nivelul 2: probat cu iPhone-ul ca punte |
| „Vino la mine” (ping) | în cod | nivelul 2: probat în ambele sensuri |
| Pauză de partajare | în cod | nivelul 2: probată |
| Hartă ca ecran principal, radar fără internet | în cod | nivelul 1: se construiește; capturi din simulator; nivelul 3 pe telefon |
| Backend: releu de pachete, aglomerație, locuri, anunțuri, statistici | în cod, în `backend/` | nivelul 1: 65 de teste; pornit local |
| Backend găzduit la `https://findme-nibiru.duckdns.org` | pornit | verificat de pe Mac (`curl`, două noduri `ffnode`); nivelul 3 din aplicația de pe telefon |
| Aglomerație în motor: grilă de 50 m, raportor, acord separat, `crowd`, `setCrowdSharing` | în `main` | nivelul 1: teste; nivelul 3 pe telefon |
| Clienți HTTP pentru backend (`FriendFinderHTTP`) | în `main` | nivelul 1: 33 de teste; nivelul 3 din aplicația de pe telefon |
| Anunțuri semnate: cod de organizator, codare, verificare, depozit, cadru mesh `0x30`, drum prin backend | în `main` | nivelul 1: teste; semnături verificate încrucișat Swift ↔ Node; nivelul 3 pe telefon |
| Locuri cu nivel de aglomerație, statistici pentru organizator, `places`, `savePlace`, `deletePlace`, `venueStats` | în `main` | nivelul 1: teste; nivelul 3 pe telefon |
| Modul de organizator: `unlockOrganizer`, `lockOrganizer`, `sendAnnouncement`, păstrat între lansări | în `main` | nivelul 1: teste; nivelul 3 pe telefon |
| Ecranele pentru utilizator: panoul „Persoane”, stratul de aglomerație, locuri, acord, anunțuri | în `main`, în `FriendFinderDemo/` | nivelul 1: se construiesc; nivelul 3 pe telefon |
| Ecranele pentru organizator: deblocare, panou, locuri, trimiterea unui anunț | în `main`, în `FriendFinderDemo/Sources/Organizer/` | nivelul 1: se construiesc; nivelul 3 pe telefon |
| Ghid de integrare | `HANDOFF.md`, adus la zi pe 12 dec 2026 | versiunea dinaintea hărții a fost folosită de un programator fără context; versiunea nouă nu a fost încercată de nimeni, deci nivelul 3 |

### Ce s-a măsurat pe hardware

Un iPhone 15 Pro (iOS 26.6.2) și un Mac care rulează același motor prin `Tools/ffnode`, la circa 1 m, pe 12 dec 2026:

- Legăturile Bluetooth se deschid în 1–4 s. Limita de scriere raportată: 512 octeți. Cel mai mare cadru: 102 octeți.
- În 10 minute, cu telefonul blocat în cea mai mare parte: 207 pachete, pauză maximă 3,4 s, nicio eroare de decriptare, nicio legătură căzută.
- După oprirea nodului 10 s, legătura s-a redeschis în 1,4 s.
- Doar pe internet, prin relee Nostr publice: prietenul a apărut în 5 s; ping în 1–5 s.
- Punte: un nod fără internet a fost văzut de un nod fără Bluetooth în 5 s, prin iPhone-ul aflat în alt grup. Telefonul nu a putut citi pachetele.

### Ce nu s-a verificat pe telefoane

Raza (20 m, buzunar, corpuri între telefoane); două iPhone-uri între ele; două iPhone-uri blocate care se descoperă; mai multe salturi pe radio real; relansarea de către iOS după ce închide aplicația; repornirea înainte de prima deblocare; consumul de baterie; mulțimi; harta, aglomerația, locurile, anunțurile, modul de organizator și ecranele lor; aplicația de pe telefon vorbind cu backend-ul găzduit.

## Ce a rămas, în ordinea în care se leagă

### 1. Aglomerația în motor și backend-ul în aplicație

Făcut: commit-urile „Add crowd density to the engine and the public API” și „Use the self-hosted backend when configured” sunt în `main`. Ce conțin:

- `FriendFinder` primește `crowd: AsyncStream<CrowdSnapshot>` și `setCrowdSharing(_:)`; `FriendFinderStatus` primește `isCrowdSharing`, `crowdAvailable`, `nearbyPhoneCount`; `FriendFinderFactory.make` primește `crowd:`.
- Motorul deține un `CrowdReporter`, îi dă fiecare poziție și păstrează acordul în starea stocată. Acordul e oprit implicit și separat de partajarea cu prietenii.
- `nearbyPhoneCount`: câte sesiuni mesh distincte s-au auzit în ultimele 60 s.
- `Composition.swift` citește adresa backend-ului din cheia `FFBackendURL` din Info.plist. Cu backend: `HTTPInternetTransport`, `HTTPCrowdService` și `HTTPVenueService`. Fără: releele Nostr, fără aglomerație.
- `ffnode` primește `--backend <URL>` și `--crowd-share`.

### 2. Anunțurile și locurile în motor și în interfața publică

Făcut, în `main` (nivelul 1: build și teste; nevăzut pe telefon):

| Piesă | Unde |
| --- | --- |
| Cod de organizator, cheie publică, jeton | `Announce/OrganizerCredentials.swift` |
| Construirea și verificarea părților semnate | `Announce/AnnouncementCodec.swift` |
| Depozitul de anunțuri | `Announce/AnnouncementStore.swift` |
| Cadrul mesh `0x30`, răspândirea, retrimiterea | `Mesh/MeshFrame.swift`, `Mesh/MeshRelay.swift`, `Engine/FriendFinderEngine.swift` |
| Locuri, statistici, sincronizare cu backend-ul | `API/Places.swift`, `Venue/VenueSync.swift`, `Venue/VenueSyncConfig.swift` |
| Clientul backend-ului | `FriendFinderHTTP/HTTPVenueService.swift` |
| Interfața publică | `API/FriendFinder.swift`, `API/Announcements.swift`, `API/Places.swift`, `API/FriendFinderConfiguration.swift` |

Ce face acum motorul:

- Cadrul `0x30` poartă o parte semnată; designul e în [WIRE_FORMAT.md](WIRE_FORMAT.md), secțiunea 2 („Announcement frames”) și secțiunea 11. Un telefon cu cheia publică din configurare verifică fiecare parte, o păstrează în depozit și emite anunțul când e complet. Orice telefon retransmite cadrul, cu sau fără cheie.
- Un telefon care are anunțuri valabile le trimite unui vecin nou imediat după salut și tuturor legăturilor din 120 în 120 s (cel mult cele 8 mai noi). Telefonul de organizator trimite imediat, apoi după 2 s și 6 s.
- Cu `VenueService`, telefonul ia anunțurile de la backend (la circa 30 s), le verifică și trimite prin Bluetooth părțile pe care nu le avea; telefonul de organizator urcă ce trimite, cu reîncercări câteva minute.
- Interfața publică: `announcements`, `FriendFinderEvent.announcementReceived`, `sendAnnouncement(text:kind:validMinutes:)`, `unlockOrganizer(code:)` și `lockOrganizer()` (starea se păstrează între lansări), `places`, `savePlace`, `deletePlace`, `venueStats`, plus `FriendFinderConfiguration.organizerPublicKeyHex` și, în `FriendFinderStatus`, `isOrganizer`, `venueAvailable`, `announcementsAvailable`. `Composition.swift` citește cheia publică din `FFOrganizerPublicKey` din Info.plist.
- `ffnode` are `--organizer-pubkey`, `--organizer-code`, `--announce`, `--announce-after`, `--announce-kind`, `--announce-valid` și `--show-text`; `scripts/venue-smoke.sh` pornește backend-ul și două noduri pentru anunțuri și locuri. Nu am găsit în documente că rularea lui ar fi fost înregistrată.

De ce semnătură: orice telefon retransmite și afișează anunțul. Fără ea, oricine ar putea trimite o alarmă falsă (decizia 41).

Ce a rămas:

- Un anunț văzut pe un telefon, trimis de un alt telefon sau de `ffnode`, prin Bluetooth și prin backend (nivelul 3 acum).
- Un anunț care ajunge la un telefon aflat la două salturi de organizator (vezi pasul 8).
- Raportarea aglomerației prin Bluetooth nu e scrisă; e în [LATER.md](LATER.md) și în [WIRE_FORMAT.md](WIRE_FORMAT.md), secțiunea 12 („Not implemented yet”).
- Cheia publică reală a organizatorului intră în `Local.xcconfig` ca `FF_ORGANIZER_PUBKEY`; nu e în depozit.

### 3. Ecranele pentru utilizator

Făcut, în `main`, în `FriendFinderDemo/` (nivelul 1: se construiesc; nevăzut pe telefon):

- Panoul de jos al hărții ca listă „Persoane”, în stilul Find My, cu „Locuri” când există locuri: `Components/BottomPanel.swift`, `Components/FriendRows.swift`, `Components/SelectedFriendCard.swift`.
- Stratul de aglomerație pe hartă și pe radar, cu legendă: `Components/CrowdLayer.swift`, `Components/FriendMapView.swift`, `Components/RadarView.swift`.
- Locurile pe hartă, pe radar și în panou, cu nivelul fiecăruia: `Components/PlaceViews.swift`, `Components/FriendPlaces.swift`.
- Acordul separat pentru raportarea aglomerației, cu explicația a ce pleacă din telefon și ce vede serverul și cu acordul oprit: `Components/CrowdConsent.swift`, `Screens/PermissionsScreen.swift`.
- Anunțurile: banner, o notificare locală pe anunț, listă, marcare ca citit: `Components/AnnouncementViews.swift`, `App/AnnouncementCenter.swift`.

Ce a rămas: aplicația trebuie văzută pe un telefon cu backend-ul pornit, de proprietar sau de cine face testele. Nu am găsit în documente nicio probă pe telefon pentru aceste ecrane. Cerința proprietarului rămâne: o aplicație simplă, ușor de urmărit, cu harta și prietenii cu nume în prim-plan.

### 4. Ecranele pentru organizator

Făcut, în `main`, în `FriendFinderDemo/Sources/Organizer/` (nivelul 1: se construiesc; nevăzut pe telefon):

- Deblocare cu codul de organizator: `OrganizerUnlockScreen.swift`; intrarea unică e `OrganizerEntryView.swift`, deschisă din meniul hărții.
- Panou cu numere: telefoane active, grupuri active, celule ocupate, evoluția pe ultima oră, cele mai aglomerate locuri și zone: `OrganizerDashboardScreen.swift`.
- Adăugarea, editarea și ștergerea unui loc: `OrganizerPlacesScreen.swift`, `OrganizerPlaceEditor.swift`.
- Compunerea și trimiterea unui anunț: `OrganizerAnnouncementsScreen.swift`.

Panoul arată numere, nu persoane (decizia 42). Pozițiile sunt criptate pe grup și nu ajung la organizator sau la server.

Ce a rămas: aceleași probe pe telefon ca la pasul 3, plus un cod de organizator real, care nu e în depozit.

### 5. Probleme deschise, găsite la review și la testele pe telefon

Harta, din review-ul independent cu capturi din simulator:

| Gravitate | Problemă | Reparație propusă |
| --- | --- | --- |
| mare | Pe telefonul real, harta poate porni pe Radar cu nota „Fără internet”, deși există internet. Alegerea automată se bazează pe `status.internetReachable`, care e fals până la prima publicare reușită. | Pornește pe Hartă cât timp nu s-a ales nimic; arată nota doar după ce internetul a fost văzut o dată și s-a pierdut. |
| mare | La text foarte mare, cardul prietenului ales lasă harta într-o fâșie, iar radarul se strânge la circa 20 de puncte. | Card compact la dimensiunile de accesibilitate; rază minimă pentru radar. |
| mare | Marcajele prietenilor apropiați își acoperă numele între ele și punctul propriu. | Desenează etichetele într-un strat deasupra discurilor; evită suprapunerea cu punctul propriu. |
| mică | Linia și eticheta prietenului ales folosesc culoarea lui și când marcajul e gri (poziție veche). | Aceeași culoare ca marcajul. |
| mică | O apăsare pe prietenul deja ales, după ce harta a fost mutată, nu o readuce. | Reîncadrează la fiecare apăsare. |
| mică | Verificarea „ținta e încă pe ecran” socotește vizibilă și zona de sub card și panou. | Scade zona acoperită. |
| mică | Fiecare schimbare de orientare redesenează toate marcajele și etichetele. | Desparte orientarea de lista de prieteni. |
| mică | Alegerea unui prieten în pauză sau fără poziție apropie harta la 160 m în jurul tău. | Nu mișca harta în acest caz. |

Motorul și transportul, din testele pe telefon. Ambele rânduri sunt făcute, în commit-ul `3492271`, în `main` (nivelul 1: confirmat în cod și în teste; nu s-a repetat probă pe telefon după reparație):

| Problemă | Stare |
| --- | --- |
| Pe internet, numele prietenului sosește târziu: profilul pleacă la 60 s, deci primele ping-uri arată „Un prieten”. | **Făcut.** `FriendFinderEngine.publishProfileToInternet()` publică profilul la pornire, când internetul devine accesibil și când se aude pe internet un membru fără nume cunoscut (cel mult o dată la 30 s, `unknownMemberProfileInterval`); testele cer același lucru și la crearea și la intrarea în grup. Teste: `theProfileIsPublishedAtStart`, `theProfileIsPublishedOnCreateAndJoinWhileRunning`, `theProfileIsPublishedWhenTheInternetBecomesReachable`, `aPacketFromAMemberWithNoKnownNamePublishesTheProfileAtMostEvery30Seconds`, în `EngineRound4FixTests.swift` |
| Un ping vechi de câteva minute, rămas pe server, e livrat la repornire. | **Făcut.** La primire, un ping trimis cu mai mult de `maxPingAge` (30 s) înainte e ignorat și numărat în `stalePings`. Test: `aPingOlderThan30SecondsIsIgnored`, în `EngineRound4FixTests.swift` |

Retransmiterea anunțurilor, din review-ul independent al variantei din `main` (12 dec 2026). Semnătura ține: niciun anunț neverificat nu e stocat sau afișat. Cele trei puncte de mai jos sunt despre trafic, nu despre alarme false. Proprietarul a hotărât pe 12 dec 2026 să rămână deocamdată așa; sunt deschise:

| Problemă | De ce contează | Reparație propusă |
| --- | --- | --- |
| Un cadru `0x30` e retransmis înainte să fie verificată semnătura (așa cere `WIRE_FORMAT.md`, secțiunea 2). | Oricine poate umple rețeaua cu cadre `0x30` false. Niciun telefon nu le afișează, dar toate le duc mai departe, în limitele de retransmitere (decizia 27). | Verifică semnătura înainte de retransmitere, sau păstrează regula și scade limita pentru cadrele care nu trec verificarea. |
| ~~Același anunț pornește din nou prin rețea la circa 5 minute.~~ **Făcut în `task/integ`** (decizia 55). | Cheia de conținut din `MeshRelay` expira după 300 s; după aceea o copie întârziată era socotită nouă. | Acum o parte verificată rămâne ținută ca văzută până expiră (regula 4a din `WIRE_FORMAT.md`); o parte care nu se verifică rămâne 300 s. Teste în `AnnouncementContentTests.swift`. Nivelul 1. |
| La o legătură nouă, un telefon primește doar cele mai noi 8 anunțuri, toate deodată. | Cu mai mult de 8 anunțuri valabile, un telefon fără internet nu le află pe cele vechi. | Trimite toate anunțurile valabile, cu pauză între ele. |

Telefonul fără grup, confirmat în cod: `AppModel.resumeIfInGroup` pornește motorul doar când există un grup. Un telefon care nu a intrat în niciun grup nu primește anunțuri, nu vede aglomerația și nu retransmite nimic. A rămas așa cu bună știință: pornirea motorului ar ține locația și Bluetooth-ul active la cineva care nu a cerut nimic, iar acordul pentru aglomerație se cere abia după intrarea în grup. Dacă anunțurile de urgență trebuie să ajungă la oricine are aplicația, e o hotărâre a proprietarului.

Traficul spre backend, din citirea codului și dintr-o probă de încărcare pe un Mac (12 dec 2026; nimic măsurat pe mașina găzduită sau pe rețea mobilă):

| Problemă | Stare |
| --- | --- |
| Publicarea prin internet se hotărăște doar la bătaia Bluetooth de 3 s (`FriendFinderEngine.sendPosition` cheamă `InternetPositionCadence.shouldPublish`). Intervalul real e următorul multiplu de 3: 20 s devine 21 s. | **Făcut în `task/integ`** (decizia 54, pull request-ul #8): `internetSendInterval` e 7 s, deci publicare la 9 s, reîmprospătare pe internet la cel mult 10 s. Nivelul 1: teste, nimic măsurat pe telefoane. |
| Un telefon cu semnal urcă pe server fiecare cadru auzit prin Bluetooth, și de la membri care publică singuri (`FriendFinderEngine.handleMeshFrame` → `InternetCourier.offerForBridge`). Toate telefoanele din preajmă urcă același cadru. | Pachetele dublate umpleau plafonul de 500 pe grup. Partea de server e reparată pe ramura `task/backend-prs` (decizia 73, din pull request-ul #12): serverul nu stochează a doua oară aceiași octeți. Partea de telefon (să nu urce pachetele unui membru văzut de curând pe internet) rămâne deschisă și neunită: strică cerința de 15 s. Backend-ul găzduit trebuie reconstruit. |
| Limita de ritm era de 20 de cereri pe secundă pe adresă: circa 46 de telefoane în spatele aceleiași adrese (Wi-Fi-ul evenimentului, NAT de operator) o atingeau. | Reparat pe ramura `task/backend-prs` (decizia 72, din pull request-ul #9): 130 pe secundă, rafală 400, pentru circa 300 de telefoane; setabil prin `FF_RATE_PER_SEC` și `FF_RATE_BURST`. Backend-ul găzduit trebuie reconstruit ca să o primească. |
| La 429, telefonul nu ține cont de `Retry-After`: `rateLimited(retryAfter:)` e citit, dar nefolosit. După trei eșecuri la rând socotește internetul căzut. | Deschis. |

Căutarea de precizie (UWB), din două review-uri independente ale nucleului din `main` (12 dec 2026). Legarea în motor (decizia 59) a închis rândurile despre răspunsul la oferta oricui, oferta fără timp, ritmul ofertelor și transportul; rămân deschise cheia din `Info.plist`, jetonul-limită pe expeditor din `PrecisionTokenReassembler` și evenimentul separat pentru `.peerEnded`. Pe 12 dec 2026, înainte de legare, nimic nu apela nucleul. Toate punctele „dovedit” au fost reproduse cu teste de probă, pe o copie; testele de probă nu sunt în depozit. Nimic nu a fost încercat pe telefoane cu UWB.

| Gravitate | Problemă | Reparație propusă |
| --- | --- | --- |
| mare, dovedit | Orice membru al grupului face telefonul altui membru să măsoare distanța și direcția față de el, fără ca acela să apese ceva și chiar dacă a pus partajarea pe pauză (`PrecisionSession.handleOffer` → `accept`). | O regulă de răspuns în sesiune: refuză dacă utilizatorul nu a acceptat cererea acestui prieten sau, cel puțin, dacă partajarea e oprită. `reset()` la ieșirea din grup. |
| mare, dovedit | Oferta nu poartă timp. Aceeași ofertă e acceptată din nou după repornire sau după alte 32 de oferte și ține radioul pornit până la 60 s. | `sentAt` în pachet și refuzul ofertelor mai vechi de circa 30 s; pachetele de precizie nu se primesc niciodată de pe internet. |
| mare, dovedit | Nicio limită de ritm la ofertele primite: 50 de oferte în 5 s au pornit 50 de sesiuni radio și 250 de pachete de răspuns. | Cel mult o ofertă nouă pe prieten la câteva secunde; restul primesc `busy`. |
| mare, dovedit | Un răspuns sosit după ce sesiunea radio a celui care a oferit a fost invalidată încheie încercarea pe ambele telefoane, în loc să o repornească (`handleAnswer` nu se uită la `restartPending` și `liveGeneration`). | Ignoră răspunsul în acest caz; oferta nouă de la următorul `tick` repornește. |
| mare, dovedit | Oferte încrucișate după o invalidare: partea cu identificatorul mai mare răspunde cu jetonul sesiunii moarte, rămâne 60 s pe „caut” și apoi renunță. | Refolosește `offering.localToken` doar când generația lui e cea vie; altfel `makeLocalToken()`. |
| mare | `FakeRanging` nu se poartă ca radioul real: după `emit(.invalidated)`, `begin` încă reușește. De aceea testele nu au prins cele două rânduri de mai sus. | La invalidare, dublura șterge `liveToken` și `runningPeerToken`. De reparat prima. |
| medie, dovedit | O ofertă falsă „de la A”, cu jeton care nu se poate decoda, oprește sesiunea în curs dintre B și A. Orice membru poate scrie orice `from`, pentru că toți au cheia grupului. | Încearcă `begin` înainte să oprești sesiunea în curs. Restul ține de modelul de încredere al grupului și trebuie scris în documente. |
| medie | Transportul nu e hotărât nicăieri: nu există tip de cadru, iar `WIRE_FORMAT.md` nu spune nimic despre pachet. | Tip nou de cadru de grup, un singur salt, niciodată urcat pe internet, sub regula 6. De scris în `WIRE_FORMAT.md` înainte de legare. |
| medie | Lipsește `NSNearbyInteractionUsageDescription` din `Info.plist`; fără el sesiunea nu poate cere permisiunea. Textul pentru cameră vorbește doar despre coduri QR. | Adaugă cheia; completează textul camerei. Nu cere cont plătit. |
| mică | Când prietenul își închide aplicația, radioul nostru rămâne pornit până la 60 s (`.peerEnded` e tratat ca pierdere trecătoare). Cât timp vin măsurători, sesiunea nu are durată maximă. | Eveniment separat pentru `.peerEnded`; motorul oprește sesiunea la închiderea ecranului; o limită de câteva minute. |
| mică | `PrecisionTokenReassembler` ține cel mult 4 jetoane în curs, pentru toți expeditorii la un loc: un membru poate bloca ofertele în mai multe părți ale altuia. | Limită pe expeditor. |

### 5f. Intrarea în grup prin apropiere (decizia 62)

Cerința proprietarului: două telefoane apropiate se pot adăuga în același grup, cu acceptul ambelor persoane. NFC nu merge (NameDrop nu e deschis aplicațiilor, Core NFC nu vorbește de la telefon la telefon), deci calea e Bluetooth plus un cod de patru cifre pe care oamenii îl compară. Formatul și motivele sunt în `WIRE_FORMAT.md` secțiunea 16 și în decizia 62.

**Gata (nivelul 1, build și teste; nimic pe telefoane):**

- Nucleul, pe ramura `task/feat-pair`: `FriendFinderKit/Sources/FriendFinderKit/Pairing/` (`PairingPacket`, `PairingCrypto`, `PairingSession`, `PairingProximity`) și testele din `Tests/FriendFinderKitTests/Pairing/`.
- API-ul public din `FriendFinder`: `startPairing(_:)`, `confirmPairingCode()`, `rejectPairingCode()`, `cancelPairing()`, fluxul `pairing` (repetă faza curentă fiecărui abonat nou; `.idle` când nu rulează nimic) și `FriendFinderStatus.pairingAvailable`. `PairingPhase` și `PairingFailure` stau în `API/Pairing.swift`.
- `FriendFinderEngine`: doar stubs marcate `// WIRING: pairing`. Fluxul dă `.idle`, metodele nu fac nimic, `pairingAvailable` rămâne fals. Aplicația ascunde intrările „Adaugă prin apropiere” și „Intră prin apropiere” cât timp e fals, deci pe un telefon cu motorul real nu apare nimic care să ducă nicăieri.
- Demo (`-FFDemoData YES`): `PairingRehearsal` (în pachet, public doar fiindcă aplicația e alt modul) rulează două `PairingSession` reale una împotriva alteia, această parte și un telefon inventat, „Ana”, cu proximitate falsă „aproape” după 2 s și 0,8 s întârziere pe fiecare pachet. Ecranele arată deci codul real. Argumente de lansare, doar în DEBUG: `-FFDemoPair inviter|joiner`, `-FFDemoPairFail mismatch|timeout|crowded|rejected`, `-FFDemoPairConfirm <secunde>` (atingerea lui „E același cod”, pentru capturi).
- Ecranele, în `FriendFinderDemo/Sources/Features/Pairing/`: o singură foaie cu pașii „Apropiați telefoanele” (două telefoane care se apropie, inel discret pentru cele 60 s), „Am găsit telefonul lui Ana”, codul (patru cifre mari, „E același cod” / „E alt cod”), așteptarea, rezultatul (apoi foaia se închide spre hartă) și fiecare eșec în cuvinte simple, cu „Încearcă din nou”. Intrări: „Adaugă prin apropiere” în „Prieteni”, „Intră prin apropiere” pe ecranul fără grup. Un telefon care e deja într-un grup e întrebat înainte de pornire. Ieșirea din aplicație (fundal) oprește căutarea și foaia o spune. Codul nu ajunge în notificări, clipboard, jurnal sau anunțuri VoiceOver; se citește cifră cu cifră doar când are focusul. Numele celuilalt telefon e tratat ca text venit de la un necunoscut (cel mult 24 de octeți, fără caractere de control, izolat pentru scrierea de la dreapta la stânga).

**Ce trebuie să facă motorul (pasul mic de legare):**

1. Cadru nou `MeshFrameType.pairing = 0x20`: nu e cadru de grup (`isGroupFrame` fals, fără `GroupTag`), se trimite cu `ttl = 0`, nu se retransmite, nu se publică pe internet și nu trece prin punte. Încărcătura e exact `PairingOutgoing.payload`.
2. `startPairing(role)`, pe coada motorului, cu motorul pornit (iar pentru invitator, într-un grup): `PairingSession(mode: .inviter(invite: currentInvite)` sau `.joiner(isInGroup: group != nil)`, `displayName: numele propriu)`, apoi `start(now:)`. Dacă rula o sesiune, o închide întâi cu `cancel(now:)`. Trimite fiecare `PairingOutgoing` întors: `.allLinks` pe toate legăturile Bluetooth deschise, `.peer(p)` doar pe legătura lui `p`. Publică `session.phase` în `pairingOut` după fiecare apel.
3. Identitatea legăturii: `PairingPeer(rawValue:)` e un număr stabil pe care motorul îl alege pentru o legătură Bluetooth (de exemplu un contor per `CBPeripheral`/conexiune). Același `PairingPeer` trebuie dat la `receive` și la `updateProximity` pentru aceeași legătură; `senderID` din antetul cadrului nu e o identitate și nu se folosește.
4. Primire: un cadru `0x20` dintr-o legătură merge la `session.receive(payload, from: peer, now:)`, doar cât există o sesiune; altfel se ignoră. Ce întoarce `receive` se trimite ca la pasul 2.
5. Proximitate: la fiecare secundă, pentru fiecare legătură, `session.updateProximity(_:peer:now:)` cu `.uwb(distanceMeters:)` (aproape = cel mult 0,3 m) sau, fără UWB, `.rssi(dBm:)` (aproape = cel puțin −45 dBm ținut o secundă; sesiunea numără secunda), `.far` când legătura dispare, `.unknown` când nu e nicio citire. Pentru RSSI: `CBPeripheral.readRSSI()` pe legăturile centrale, iar pe cele periferice valoarea ultimului pachet primit, dacă platforma o dă; altfel o legătură fără citire nu e niciodată „aproape”. Atenție: schimbul de jetoane UWB (cadrul `0x13`) e sigilat cu cheia grupului, iar cel care intră nu are încă una, deci UWB-ul pentru împerechere cere un schimb propriu, fără grup; până atunci merge doar RSSI.
6. Ceas: `tick(now:)` din secundă în secundă cât există o sesiune (bătaia de 3 s a motorului e prea rară pentru retrimiteri), inclusiv cele 3 s de după rezultat, cât sesiunea repetă ultimul pachet (`farewellDuration`); apoi sesiunea se aruncă, dar faza rămâne publicată până la următorul `startPairing` sau până la `cancelPairing`, care o aduce la `.idle`.
7. Acțiuni: `confirmPairingCode()` apelează `userConfirmedCode(now:)`, `rejectPairingCode()` apelează `userRejectedCode(now:)`, `cancelPairing()` apelează `cancel(now:)`. Toate trimit ce întorc.
8. Rezultat: când faza devine `.done`, o singură dată, `takeOutcome()`: `.join(invite)` intră în grup; `.replaceGroup(invite)` părăsește întâi grupul curent; `.invited(joinerName:)` nu cere nimic (doar jurnal fără nume). Același cod ca la `join(_:)` pe cale QR (inclusiv pornirea transporturilor), apoi se publică `.done`.
9. `stop()` și închiderea aplicației din prim-plan opresc sesiunea (`cancel`). Modul e doar în prim-plan: aplicația deja anulează la trecerea în fundal, motorul trebuie să o facă și el.
10. `FriendFinderStatus.pairingAvailable = true` când pașii de mai sus sunt legați. Jurnalul: doar „pairing started/ended/cancelled”; niciodată numele, codul, invitația, cheile.
11. Teste de motor: două motoare cu transport de test, fiecare cu un `PairingSession`; cadrul `0x20` nu se retransmite, nu ajunge pe internet, nu e acceptat fără sesiune; ieșirea din grup la `.replaceGroup`.

**Cum testezi pe două telefoane, odată legat:** instalează aplicația pe ambele, cu Bluetooth pornit și aplicația deschisă (pe ecran). Pe primul, intrat într-un grup: „Prieteni” → „Adaugă prin apropiere”. Pe al doilea: ecranul fără grup → „Intră prin apropiere” (sau, dacă e într-un grup, la fel din ecranul fără grup după ce a ieșit, ori din „Prieteni” cu întrebarea de ieșire din grup). Lipește telefoanele spate în spate. Trebuie să apară „Am găsit telefonul lui …” pe ambele, apoi aceleași patru cifre; compară-le uitându-te la celălalt telefon și apasă „E același cod” pe ambele. Încearcă și: un al treilea telefon în același mod ținut aproape (trebuie „Prea multe telefoane aproape”, fără cifre), telefoanele depărtate înainte de apăsare, „E alt cod” pe unul, nimeni nu apasă 60 s, aplicația trimisă în fundal, două încercări una după alta (cifre noi de fiecare dată). Notează la ce distanță se găsesc telefoanele în practică (pragul −45 dBm poate cere atingerea lor).

**Ce poate verifica doar un om cu două telefoane reale:** că RSSI-ul ajunge la −45 dBm la distanța de lipire pe modelele tale (altfel pragul se ajustează în `PairingConfig`); că UWB-ul dă ≤ 0,3 m, când există; că cele patru cifre sunt aceleași pe ambele ecrane; că al treilea telefon e refuzat; felul în care se comportă Bluetooth când aplicația e în prim-plan pe ambele; vibrațiile; citirea cu VoiceOver; Liquid Glass pe iOS 26 și aspectul pe telefoane mici.

### 6. Găzduirea backend-ului

Făcut pe 12 dec 2026. Backend-ul rulează la `https://findme-nibiru.duckdns.org`, pe o mașină Oracle Cloud (ARM, un procesor, 6 GB de memorie), ca proiect Docker Compose din `backend/deploy/`: backend-ul, cu Caddy în față pentru HTTPS. Pașii de instalare și de actualizare sunt în `backend/README.md`, secțiunea „Hosting it”.

Verificat din afară, cu `curl`: `/healthz`; refuzul fără cheia API; rutele de organizator cu și fără jeton; un loc salvat rămâne după repornirea backend-ului; un anunț semnat cu alt cod e refuzat, iar unul semnat corect e primit; limita de ritm ține și când clientul trimite antete de proxy falsificate.

Verificat cu două noduri `ffnode` pe același Mac, fără Bluetooth, cu `--backend` și `--crowd-share`: s-au văzut unul pe altul cu sursa „internet”, fără erori de decriptare, iar statisticile au arătat 2 telefoane, 2 celule și 1 grup.

Verificat prin repornirea mașinii: backend-ul a răspuns din nou după circa 40 de secunde, fără nicio intervenție.

Pe 12 dec 2026 seara, backend-ul a fost reinstalat cu reparațiile din review-ul de securitate (pull request-ul #2) și verificat din nou din afară: `/healthz`, refuzul fără cheie, rutele de organizator cu și fără jeton, un loc salvat rămâne după repornire, opt cereri la câte 5 secunde pe aceeași conexiune fără niciun 502.

Tot pe 12 dec 2026 seara, cu două noduri `ffnode` pe același Mac, fără Bluetooth: `scripts/venue-smoke.sh 45` a trecut pe un backend local (anunțul trimis de nodul organizator a ajuns la celălalt nod după 27 s; locul a apărut), iar aceeași probă făcută de mână pe backend-ul găzduit, cu codul real de organizator, a trecut și ea (un anunț de probă valabil un minut, primit după 28 s). Asta e nivelul 1: niciun telefon.

Neverificat: aplicația de pe telefon vorbind cu această adresă.

De știut:

- Cheia API, cheia publică și jetonul de organizator sunt pe mașină, în `/opt/findme/backend/deploy/.env`. Codul de organizator e doar la cine a instalat backend-ul și nu e în depozit; fără el nu se pot semna anunțuri pentru această cheie publică.
- Backend-ul pornește cu `FF_MIN_COUNT=1`, potrivit pentru teste cu câteva telefoane. Pentru eveniment: 3 sau mai mult, ca un număr să nu descrie niciodată un singur telefon.
- În `Local.xcconfig`: `FF_BACKEND_URL = https:/$()/findme-nibiru.duckdns.org`, `FF_BACKEND_KEY` și `FF_ORGANIZER_PUBKEY` (variabila există în `Base.xcconfig`, goală; valoarea reală nu e în depozit).
- Numele e un subdomeniu DuckDNS gratuit. Dacă adresa mașinii se schimbă, se actualizează pe duckdns.org.

### 7. Documente de adus la zi

- `HANDOFF.md`: adus la zi pe 12 dec 2026 pentru tot ce e în `main` (aglomerație, locuri, anunțuri, modul de organizator, `FriendFinderHTTP`, regulile aplicației gazdă). Nu a fost încercat de un programator fără context, ca ghidul inițial. La ce intră în `main` de acum încolo, de exemplu UWB (decizia 46), trebuie completat.
- `PLAN.md`: acoperă M1–M3 din planul inițial; ce s-a adăugat după M3 e într-o secțiune separată, cu starea fiecărui punct.
- `TESTS_DEVICE.md` are doar pașii pentru M1. Lipsesc internetul, puntea, ping-ul și funcțiile noi (aglomerație, locuri, anunțuri, organizator). Nu s-a atins aici.

### 8. Teste care cer mai multe telefoane

- 20 m, cu un telefon blocat în buzunar (criteriul M1).
- Un telefon în mod avion, văzut prin al treilea (criteriul M2), cu trei iPhone-uri.
- Cinci oameni care n-au văzut aplicația se găsesc într-un parc (criteriul M3).
- Un anunț care ajunge la un telefon aflat la două salturi de organizator.
- **Semnalul Bluetooth ca distanță** (DECISIONS 65, nemăsurat pe telefoane): două telefoane în grup, deschise, la 0,3 m, 2 m, 5 m și 15 m unul de altul, mai întâi pe masă, apoi unul în buzunar. Notează banda de pe fiecare telefon (partea centrală are citire, cealaltă poate să nu aibă) și estimarea din diagnostic după 10 s de stat pe loc. Așteptat: 0,3 m „lângă tine”, 2 m „la 1–3 m”, 5 m „la câțiva metri”, 15 m „aproape, sub 20 m”; cu telefonul în buzunar, o bandă mai departe. Dacă ies sistematic alte benzi, se schimbă `referenceRSSI` și `pathLossExponent` din `ProximityConfig`. Apoi cu aplicația în fundal și cu ecranul blocat 30 s: banda trebuie să rămână (citirile continuă cât legătura primește cadre).
- **Poziția împrumutată** (DECISIONS 66): un telefon fără GPS bun (mod avion cu Bluetooth pornit, în interior, sau după „Resetare locație”) lângă unul cu GPS bun, la mai puțin de 3 m: după câteva secunde punctul propriu trebuie să zică „poziție aproximativă, de la <nume>” și să stea lângă prieten, iar al treilea telefon să vadă pe primul cu o precizie de cel puțin 31 m. Apoi depărtează-i la 10 m: împrumutul trebuie să se oprească. Verifică și că două telefoane cu GPS bun, la 50 m unul de altul, nu împrumută nimic.

## Extensia pentru Dynamic Island și ecranul blocat

Proiectul are două ținte: `FriendFinderDemo` (aplicația) și `FriendFinderWidgets` (extensia cu Live Activity, decizia 61). Extensia se construiește și se încorporează singură (`FriendFinderDemo.app/PlugIns/FriendFinderWidgets.appex`) când construiești schema aplicației; nu există o schemă separată de rulat.

- **Identificatori.** Extensia are identificatorul aplicației plus `.widgets` (`app.findme.FriendFinderDemo.widgets`). Cu un `PRODUCT_BUNDLE_IDENTIFIER` propriu în `Local.xcconfig` (de exemplu `app.findme.FriendFinderDemo.numele-tau`), extensia devine `…numele-tau.widgets` fără altă schimbare. Același `DEVELOPMENT_TEAM` se aplică ambelor ținte.
- **Semnare.** Cu un Apple ID gratuit, Xcode creează singur două profiluri (aplicația și extensia). Nu e nevoie de nicio capacitate. Dacă Xcode se plânge că `….widgets` nu e disponibil, e aceeași problemă ca la aplicație: alege un nume propriu în `Local.xcconfig`.
- **Fișiere.** `Widgets/` (doar extensia), `Shared/` (în ambele ținte: atributele activității și paleta prietenilor), `Config/Widgets.xcconfig` și `Config/WidgetInfo.plist`. Aplicația are `NSSupportsLiveActivities` în `Config/Info.plist`; codul aplicației e în `Sources/Features/LiveSearch/`.
- **Verificare fără telefon.** Aceeași comandă ca înainte (`xcodebuild … -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`), apoi caută `PlugIns/FriendFinderWidgets.appex`. Pe simulator, build-ul fără semnare nu se instalează; semnează ad hoc întâi `codesign -f -s - …appex` și apoi `.app`.
- **De încercat pe telefon.** Selectează un prieten pe hartă sau deschide busola lui și blochează telefonul (activitatea pornește doar pentru un prieten ales de tine, nu pentru cel pe care ultra-wideband îl alege singur; când ultra-wideband dă o măsurătoare proaspătă, activitatea arată distanța și direcția ei, cu „măsurat precis”): apare bannerul cu prenumele, săgeata și distanța. Pe un iPhone cu Dynamic Island, ieși din aplicație: săgeata și distanța apar în insulă; apasă lung ca să o extinzi. Oprește partajarea sau închide cardul prietenului: activitatea dispare. Rândul „Arată căutarea pe ecranul blocat și în Dynamic Island” din meniul „…” o oprește. Cu aplicația în fundal, actualizările se răresc (aplicația rulează doar când o trezesc Bluetooth sau locația); după 60 s fără actualizare se vede „poziție veche”.

## Cum testezi cu un singur telefon

`Tools/ffnode` rulează motorul real pe Mac. Aplicația are, doar în build-urile de depanare, argumente de lansare care o conduc fără atingeri: `-FFAutoName`, `-FFAutoCreate`, `-FFAutoJoin <invitație>`, `-FFAutoLeave`, `-FFAutoStart`, `-FFAutoPing`, `-FFLogToStdout`. Jurnalul ajunge și în `Documents/ff-automation.jsonl`, în containerul aplicației.

Trei scenarii folosite pe 12 dec 2026:

| Ce probezi | Nod pe Mac | Telefon |
| --- | --- | --- |
| Bluetooth direct | `ffnode run --name Mac --create` | intră în grup cu invitația afișată |
| Doar internet | `ffnode run --name Mac --create --no-bluetooth --internet nostr` | intră în grup |
| Punte | nodul A: `--create --internet none`; nodul C: `--join <invitație> --no-bluetooth --internet nostr` | într-un grup al lui, cu internet; C trebuie să-l vadă pe A cu sursa „punte” |

Aplicația pornită din linia de comandă cere telefonul deblocat:

```sh
xcrun devicectl device process launch --console --terminate-existing \
  --device <identificator> <bundle id> -- \
  -FFAutoLeave YES -FFAutoName Test -FFAutoJoin "<invitație>" -FFAutoStart YES -FFLogToStdout YES
```

`ffnode` nu afișează niciodată coordonatele unui prieten, doar distanța: prietenul e un telefon real, la adresa reală a cuiva.

## Capcane întâlnite

- **Două telefoane pe același Mac nu se pot testa între ele din două procese.** Două procese împart un singur adaptor Bluetooth și nu se văd. De aceea nodul de pe Mac are nevoie de un telefon real ca pereche.
- **`AsyncStream` dă fiecare valoare unui singur cititor.** Fiecare acces la un flux public întoarce un flux nou, pornit cu valoarea curentă.
- **Aplicația nu importă CoreLocation.** Poziția proprie vine din fluxul `me` al pachetului și e desenată ca marcaj obișnuit, nu cu punctul albastru al MapKit.
- **Fără trasee pe alei.** `MKDirections` ar trimite la Apple pozițiile în clar (decizia 36).
- **O citire eșuată din Keychain nu înseamnă „fără grup”.** După o relansare înainte de prima deblocare, motorul nu salvează nimic și reîncearcă (decizia 30).
- **Fără semnal, aglomerația nu se vede.** Se numără doar telefoanele cu semnal care au acceptat raportarea. Locul cel mai plin poate apărea gol. Rapoartele duse prin Bluetooth sunt în [LATER.md](LATER.md).
