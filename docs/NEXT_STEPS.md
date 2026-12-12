# Ce e gata și ce a rămas

Stare la 12 dec 2026. Scris pentru cine preia proiectul fără să fi văzut cum s-a ajuns aici.

Citește întâi [README.md](../README.md) pentru instalare, apoi [DECISIONS.md](DECISIONS.md): intrările 35–43 sunt cerințele cele mai noi ale proprietarului și au întâietate față de DESIGN.md.

## Cine lucrează la ce acum

Două sesiuni lucrează în paralel din 12 dec 2026 seara. Ca să nu se calce:

| Pas din „Ce a rămas” | Cine | Stare |
| --- | --- | --- |
| 1. Aglomerația în motor, backend-ul în aplicație | sesiunea inițială | gata, în `main` |
| 2. Anunțurile și locurile în motor și în interfața publică | sesiunea inițială | în `main` din 12 dec 2026 seara: cadru mesh `0x30`, verificarea semnăturii, răspândire prin Bluetooth și prin backend, locuri, mod organizator; verificarea independentă e în curs. A doua sesiune: compară ramura `step2-announcements-places` cu `main` înainte de orice unire |
| 3. Ecranele pentru utilizator | sesiunea inițială | în `main`: panoul „Persoane”, strat de aglomerație, locuri, acord, anunțuri; verificarea independentă e în curs; neprobat pe telefon |
| 4. Ecranele pentru organizator | sesiunea inițială | în `main`: deblocare, panou, locuri, trimiterea unui anunț; neprobat pe telefon |
| 5. Problemele deschise | sesiunea inițială; din 17:15 și a doua sesiune | în lucru; a doua sesiune are reparațiile hărții pe ramura `step5-map-fixes`, neunită |
| 5b. Căutare de precizie cu UWB pentru ultimii metri (decizia 46) | sesiunea inițială | în lucru din 17:20, pe ramura locală `task/precision-core`; a doua sesiune să nu o înceapă |
| 6. Găzduirea backend-ului | cine a preluat | gata: `https://findme-nibiru.duckdns.org`, pe mașina Oracle Cloud; verificat din afară pe 12 dec 2026 |
| 7. Documente de adus la zi | cine a preluat | de început; `HANDOFF.md` și `TESTS_DEVICE.md` după ce pașii 2–4 ajung în `main` |
| 8. Teste cu mai multe telefoane | cine a preluat, cu proprietarul | pașii de test se scriu acum în `TESTS_DEVICE.md`; testele le face proprietarul |

**Atenție, suprapunere:** pe 12 dec 2026, la 17:12, proprietarul i-a cerut și sesiunii a doua („cine a preluat”) să lucreze la tot ce poate, inclusiv la pașii 2–5. A doua sesiune nu unește nimic din pașii 2–5 în `main` fără `git pull` și fără să verifice că sesiunea inițială nu a urcat deja același lucru; ce are gata stă pe ramurile din tabel, urcate pe GitHub. Sesiunea inițială: înainte să urci cod pentru pașii 2–5, uită-te la acele ramuri și întreabă proprietarul care variantă rămâne.

Cine a preluat: nu începe pașii 2–5 cât timp tabelul îi arată „în lucru”. Fă `git pull` înainte de fiecare pas; tabelul se actualizează la fiecare push al sesiunii inițiale. Dacă un pas rămâne „în lucru” fără commit-uri noi în `main` mai mult de câteva ore, întreabă proprietarul înainte să-l preiei.

Ce poți face imediat, fără să atingi codul la care se lucrează:

- Instalarea din README pe Mac-ul tău și pe telefonul tău.
- Pasul 6 e făcut, vezi secțiunea lui mai jos. Cheia API și cheia publică de organizator pentru `Local.xcconfig` nu sunt în depozit: cere-le celui care a instalat backend-ul.
- Pasul 8: cu două iPhone-uri, testele din `TESTS_DEVICE.md` pentru M1. Cu trei, puntea: un telefon în mod avion cu Bluetooth pornit, al doilea cu semnal lângă el, al treilea departe, cu Bluetooth oprit; al treilea trebuie să-l vadă pe primul cu sursa „prin alt telefon”.
- Scrie în `TESTS_DEVICE.md` pașii pentru internet, punte și „Vino la mine”, pe modelul celor pentru M1.

## Pe scurt

- **Merge și e probat pe telefon:** găsirea prietenilor prin Bluetooth, prin internet și prin punte; „Vino la mine”; pauza.
- **Scris și testat, dar nelegat în aplicație:** anunțurile organizatorului, locurile cu nivel de aglomerație, statisticile pentru organizator.
- **Nescris:** ecranele pentru aglomerație, locuri, anunțuri și modul de organizator.

Totul e pe ramura `main`. Ramurile `m1-bluetooth-direct`, `m2-internet-bridge` și `m3-demo` marchează sfârșitul fiecărui milestone.

## Ce e gata

| Zonă | Stare | Dovadă |
| --- | --- | --- |
| Mesh Bluetooth, ambele roluri, state restoration | în cod | teste automate; legătură reală Mac ↔ iPhone |
| Criptare de grup, invitație prin QR | în cod | teste, inclusiv vectori calculați independent |
| Internet prin relee Nostr | în cod | probat pe relee reale |
| Punte Bluetooth → internet | în cod | probat cu iPhone-ul ca punte |
| „Vino la mine” (ping) | în cod | probat în ambele sensuri |
| Pauză de partajare | în cod | probat |
| Hartă ca ecran principal, radar fără internet | în cod | capturi din simulator; neprobat pe telefon |
| Backend: releu de pachete, aglomerație, locuri, anunțuri, statistici | în cod | 55 de teste; pornit local |
| Nucleu de aglomerație: grilă, raportor, client HTTP | în cod | teste |
| Anunțuri semnate: cod de organizator, codare, verificare, depozit | în cod | teste; semnături verificate încrucișat Swift ↔ Node |
| Locuri și sincronizarea lor cu backend-ul | în cod | teste |
| Ghid de integrare | `HANDOFF.md` | un programator fără context a integrat pachetul doar după el |

### Ce s-a măsurat pe hardware

Un iPhone 15 Pro (iOS 26.6.2) și un Mac care rulează același motor prin `Tools/ffnode`, la circa 1 m, pe 12 dec 2026:

- Legăturile Bluetooth se deschid în 1–4 s. Limita de scriere raportată: 512 octeți. Cel mai mare cadru: 102 octeți.
- În 10 minute, cu telefonul blocat în cea mai mare parte: 207 pachete, pauză maximă 3,4 s, nicio eroare de decriptare, nicio legătură căzută.
- După oprirea nodului 10 s, legătura s-a redeschis în 1,4 s.
- Doar pe internet, prin relee Nostr publice: prietenul a apărut în 5 s; ping în 1–5 s.
- Punte: un nod fără internet a fost văzut de un nod fără Bluetooth în 5 s, prin iPhone-ul aflat în alt grup. Telefonul nu a putut citi pachetele.

### Ce nu s-a verificat pe telefoane

Raza (20 m, buzunar, corpuri între telefoane); două iPhone-uri între ele; două iPhone-uri blocate care se descoperă; mai multe salturi pe radio real; relansarea de către iOS după ce închide aplicația; repornirea înainte de prima deblocare; consumul de baterie; mulțimi; harta, aglomerația, locurile și anunțurile.

## Ce a rămas, în ordinea în care se leagă

### 1. Aglomerația în motor și backend-ul în aplicație

Făcut: commit-urile „Add crowd density to the engine and the public API” și „Use the self-hosted backend when configured” sunt în `main`. Ce conțin:

- `FriendFinder` primește `crowd: AsyncStream<CrowdSnapshot>` și `setCrowdSharing(_:)`; `FriendFinderStatus` primește `isCrowdSharing`, `crowdAvailable`, `nearbyPhoneCount`; `FriendFinderFactory.make` primește `crowd:`.
- Motorul deține un `CrowdReporter`, îi dă fiecare poziție și păstrează acordul în starea stocată. Acordul e oprit implicit și separat de partajarea cu prietenii.
- `nearbyPhoneCount`: câte sesiuni mesh distincte s-au auzit în ultimele 60 s.
- `Composition.swift` citește adresa backend-ului din cheia `FFBackendURL` din Info.plist. Cu backend: `HTTPInternetTransport` și `HTTPCrowdService`. Fără: releele Nostr, fără aglomerație.
- `ffnode` primește `--backend <URL>` și `--crowd-share`.

### 2. Anunțurile și locurile în motor și în interfața publică

Piesele există și sunt testate; nimic nu le cheamă încă.

| Piesă | Unde |
| --- | --- |
| Cod de organizator, cheie publică, jeton | `Announce/OrganizerCredentials.swift` |
| Construirea și verificarea părților semnate | `Announce/AnnouncementCodec.swift` |
| Depozitul de anunțuri | `Announce/AnnouncementStore.swift` |
| Locuri, statistici, sincronizare | `API/Places.swift`, `Venue/VenueSync.swift` |
| Clientul backend-ului | `FriendFinderHTTP/HTTPVenueService.swift` |

De făcut:

- Tip nou de cadru mesh, `0x30`, cu o parte semnată ca încărcătură. Designul e în [WIRE_FORMAT.md](WIRE_FORMAT.md), secțiunea 12.
- Motorul verifică fiecare parte cu cheia publică din configurare, o pune în depozit, emite anunțul când e complet și îl retrimite fiecărui vecin nou și la două minute, cât e valid.
- Un telefon cu semnal ia anunțurile de la backend, le verifică și le dă mai departe prin Bluetooth. Un telefon de organizator urcă ce trimite.
- Interfața publică: fluxul de anunțuri, un eveniment la anunț nou, `sendAnnouncement(text:kind:validMinutes:)`, deblocarea modului de organizator cu codul, fluxul de locuri, salvarea și ștergerea unui loc, statisticile.
- Cheia publică a organizatorului intră în `FriendFinderConfiguration`; aplicația o citește din Info.plist.
- `ffnode` primește opțiuni pentru a trimite și a afișa anunțuri, ca testul pe hardware să fie posibil cu un singur telefon.

De ce semnătură: orice telefon retransmite și afișează anunțul. Fără ea, oricine ar putea trimite o alarmă falsă (decizia 41).

### 3. Ecranele pentru utilizator

- Panoul de jos al hărții ca listă „Persoane”, în stilul Find My. Acum e un șir de etichete.
- Stratul de aglomerație pe hartă și pe radar.
- Locurile pe hartă și într-o listă, cu nivelul fiecăruia: liber, moderat, aglomerat, foarte aglomerat.
- Acordul separat pentru raportarea aglomerației, cu explicația a ce pleacă din telefon.
- Anunțurile: banner, notificare locală, listă.

Proprietarul vrea o aplicație simplă, ușor de urmărit, cu harta și prietenii cu nume în prim-plan.

### 4. Ecranele pentru organizator

- Deblocare cu codul de organizator.
- Panou: telefoane active, grupuri active, harta de aglomerație, clasamentul locurilor, evoluția pe ultima oră.
- Adăugarea și ștergerea unui loc.
- Compunerea și trimiterea unui anunț.

Panoul arată numere, nu persoane (decizia 42). Pozițiile sunt criptate pe grup și nu ajung la organizator sau la server.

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

Motorul și transportul, din testele pe telefon:

| Problemă | Reparație propusă |
| --- | --- |
| Pe internet, numele prietenului sosește târziu: profilul pleacă la 60 s, deci primele ping-uri arată „Un prieten”. | Publică profilul imediat la pornire, la intrarea în grup și când apare un membru necunoscut. |
| Un ping vechi de câteva minute, rămas pe server, e livrat la repornire. | Ignoră ping-urile mai vechi de 30 s la primire. |

### 6. Găzduirea backend-ului

Făcut pe 12 dec 2026. Backend-ul rulează la `https://findme-nibiru.duckdns.org`, pe o mașină Oracle Cloud (ARM, un procesor, 6 GB de memorie), ca proiect Docker Compose din `backend/deploy/`: backend-ul, cu Caddy în față pentru HTTPS. Pașii de instalare și de actualizare sunt în `backend/README.md`, secțiunea „Hosting it”.

Verificat din afară, cu `curl`: `/healthz`; refuzul fără cheia API; rutele de organizator cu și fără jeton; un loc salvat rămâne după repornirea backend-ului; un anunț semnat cu alt cod e refuzat, iar unul semnat corect e primit; limita de ritm ține și când clientul trimite antete de proxy falsificate.

Verificat cu două noduri `ffnode` pe același Mac, fără Bluetooth, cu `--backend` și `--crowd-share`: s-au văzut unul pe altul cu sursa „internet”, fără erori de decriptare, iar statisticile au arătat 2 telefoane, 2 celule și 1 grup.

Verificat prin repornirea mașinii: backend-ul a răspuns din nou după circa 40 de secunde, fără nicio intervenție.

Neverificat: aplicația de pe telefon vorbind cu această adresă.

De știut:

- Cheia API, cheia publică și jetonul de organizator sunt pe mașină, în `/opt/findme/backend/deploy/.env`. Codul de organizator e doar la cine a instalat backend-ul și nu e în depozit; fără el nu se pot semna anunțuri pentru această cheie publică.
- Backend-ul pornește cu `FF_MIN_COUNT=1`, potrivit pentru teste cu câteva telefoane. Pentru eveniment: 3 sau mai mult, ca un număr să nu descrie niciodată un singur telefon.
- În `Local.xcconfig`: `FF_BACKEND_URL = https:/$()/findme-nibiru.duckdns.org`, `FF_BACKEND_KEY` și, după ce pasul 2 adaugă variabila, `FF_ORGANIZER_PUBKEY`.
- Numele e un subdomeniu DuckDNS gratuit. Dacă adresa mașinii se schimbă, se actualizează pe duckdns.org.

### 7. Documente de adus la zi

- `HANDOFF.md` descrie pachetul dinaintea hărții, a aglomerației, a locurilor și a anunțurilor.
- `TESTS_DEVICE.md` are doar pașii pentru M1. Lipsesc internetul, puntea, ping-ul și funcțiile noi.
- `PLAN.md` acoperă M1–M3 din planul inițial.

### 8. Teste care cer mai multe telefoane

- 20 m, cu un telefon blocat în buzunar (criteriul M1).
- Un telefon în mod avion, văzut prin al treilea (criteriul M2), cu trei iPhone-uri.
- Cinci oameni care n-au văzut aplicația se găsesc într-un parc (criteriul M3).
- Un anunț care ajunge la un telefon aflat la două salturi de organizator.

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
