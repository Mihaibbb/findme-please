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

## 12 dec 2026 · M1, după review-uri și primul test pe telefon

| # | Decizie | Respins | Motiv |
| --- | --- | --- | --- |
| 25 | Anularea retransmisiei la auzirea unei copii e oprită implicit; rămâne în spatele unui comutator din `MeshConfig`. | Activă, ca în textul inițial al planului. | Bitchat însuși o exclude pentru tipurile pe care sincronizarea lui nu le stochează; toate cadrele noastre sunt de acest fel. Un telefon aflat „în spatele” unui releu nu are altă cale de a primi cadrul. |
| 26 | Fiecare cadru pleacă pe toate legăturile deschise. O retransmisie ocolește doar legătura pe care a sosit cadrul. | O singură legătură per vecin, aleasă după sesiunea din salut. | Salutul nu e autentificat: un telefon care pretinde sesiunea unui vecin real îi putea tăia acestuia legătura. Costul: două telefoane cu două legături își trimit fiecare cadru de două ori; deduplicarea elimină copia. |
| 27 | Limite de ritm: 60 de cadre pe secundă la intrare pe o legătură (rafală 120); la retransmisie 20 pe secundă per legătură de intrare și 2 pe secundă per expeditor. | 20 pe secundă la intrare, fără buget de retransmisie. | Limita veche era sub traficul cinstit dintr-o mulțime, iar un singur vecin care inunda sufoca toate legăturile din aval. |
| 28 | Memoria de deduplicare ține 16.384 de intrări, cu cheie compactă. | 1.000 de intrări, ca în Bitchat. | La ritmul acceptat, 1.000 de intrări se goleau în 50 de secunde, iar un cadru vechi, încă valid 240 de secunde, putea fi reluat în toată rețeaua. |
| 29 | Motorul trimite din temporizator, dar și la sosirea unei poziții sau a unui cadru din grup, dacă ultima trimitere e mai veche decât intervalul. | Doar din temporizator. | Plasă de siguranță pentru momentele în care iOS încetinește temporizatoarele unei aplicații din fundal. Ritmul nu crește: decizia „e timpul?” e una singură. |
| 30 | O citire eșuată din Keychain nu mai e tratată ca „fără grup”: motorul nu salvează nimic și reîncearcă la deblocare. | Tratarea oricărui eșec ca stare goală. | După o relansare din fundal înainte de prima deblocare, starea goală ar fi suprascris grupul real. |
| 31 | Interfața publică primește `FriendFinderFactory.make(configuration:internet:)`. | Construirea motorului din aplicație. | Aplicația gazdă nu trebuie să cunoască piesele interne. |
| 32 | Aplicația are comenzi de automatizare doar în build-urile de depanare; `Tools/ffnode` rulează motorul real pe Mac, ca al doilea nod de test. | Teste doar manuale. | Proprietarul a cerut ca testele să fie făcute fără el, cât se poate. Nimic din acestea nu ajunge într-un build de lansare. |
| 33 | Evenimentele Nostr folosesc un tip propriu (4313), nu tipul „courier drop” al Bitchat (1401). | Tipul 1401. | Testul pe relee reale a arătat că toate cele patru îl acceptă; nu amestecăm pachetele noastre cu ale utilizatorilor Bitchat. |
| 34 | Iconița aplicației e desenată de un script din depozit (`scripts/make-app-icon.swift`), după schița primită de la proprietar. | Imagine adusă din afară. | Reproductibilă și fără drepturi de autor străine. |

## 12 dec 2026 · Schimbări de domeniu cerute de proprietar

Cerute în conversație, peste ce spune DESIGN.md. Unde cele două diferă, intrările de mai jos au întâietate.

| # | Decizie | Respins | Motiv |
| --- | --- | --- | --- |
| 35 | Ecranul principal e o hartă, în stilul Find My: Apple Maps cu prietenii ca puncte cu nume; fără internet, aceeași vedere trece pe un radar fără date de hartă. | Doar busolă; hartă offline cu date incluse. | Cerința proprietarului. Radarul nu cere date sau licențe. Harta offline reală rămâne în LATER.md. |
| 36 | Spre prietenul ales se desenează o linie dreaptă, nu un traseu pe alei. Poziția proprie vine din pachet, nu din punctul albastru al MapKit. | Traseu de mers cu `MKDirections`. | Un traseu ar trimite la Apple, în clar, poziția ta și a prietenului. |
| 37 | Aglomerație: cu acord separat, oprit implicit, telefonul raportează la un minut celula de 50 m în care se află, sub un cod aleatoriu schimbat la 10 minute. Fără nume, fără grup, fără poziție exactă. | Poziții exacte; identități; numărare doar locală. | Cerința proprietarului („ca Google Maps sau Waze”). Regula „nicio poziție în clar nu părăsește telefonul” se relaxează doar pentru cine a acceptat și doar pentru indicele celulei. |
| 38 | Grilă automată de celule de 50 m, definită pe telefon; pentru server o celulă e un text opac. Nivelul unei celule vine din ponderea ei în totalul zonei. | Zone numite desenate de organizator. | Alegerea proprietarului. Numărăm doar telefoanele cu aplicația, deci ponderea e mai cinstită decât numărul absolut. |
| 39 | Backend propriu (Node, fără dependențe, totul în memorie): releu de pachete criptate, numărare de aglomerație, locuri, anunțuri. | Doar relee Nostr publice. | Cerința proprietarului. Fără backend configurat, aplicația cade pe releele Nostr și nu are aglomerație. |
| 40 | Locuri (restaurant, bar, scenă, intrare, toalete, punct medical) definite de organizator; fiecare utilizator vede cât de aglomerat e fiecare. | Locuri luate dintr-un serviciu de hărți. | Organizatorul își cunoaște incinta; nimic nu se caută la terți. |
| 41 | Anunțuri ale organizatorului către toate telefoanele, prin Bluetooth din telefon în telefon și prin backend. Fiecare anunț e semnat (Ed25519) și verificat de fiecare telefon; cheia publică a organizatorului e în configurarea aplicației. | Anunțuri nesemnate; cheie simetrică comună. | Orice telefon retransmite și afișează anunțul; fără semnătură, oricine ar putea trimite o alarmă falsă. O cheie comună ar fi în fiecare telefon, deci tot falsificabilă. |
| 42 | Modul de organizator se deblochează cu un cod lung; din el se derivă cheia de semnare și jetonul pentru backend. Organizatorul vede totaluri, celule și locuri, nu persoane. | Un panou cu poziția fiecărui participant. | Pozițiile sunt criptate pe grup și nu ajung la organizator sau la server; un panou cu persoane ar cere urmărirea tuturor. Personalul propriu poate fi văzut printr-un grup obișnuit. |
| 43 | Pentru test, backend-ul rulează pe Mac-ul de dezvoltare, expus printr-un tunel Cloudflare temporar. | Găzduire permanentă acum. | Alegerea proprietarului. Adresa se schimbă la fiecare pornire; pentru demo trebuie o gazdă stabilă. |
| 44 | Pentru demo, backend-ul va rula pe o mașină Oracle Cloud, pusă la punct de colegul care a preluat o parte din lucru. | Render, Fly.io, tunel permanent. | Alegerea proprietarului. |
| 45 | Backend-ul găzduit stă în spatele lui Caddy, care ia singur certificatul, la un nume DuckDNS (`findme-nibiru.duckdns.org`). Portul backend-ului nu e publicat; Caddy șterge antetul `CF-Connecting-IP` venit de la client. | HTTP simplu către adresa IP, cu excepție de la regulile iOS; un nume `sslip.io`. | iOS refuză HTTP către o adresă publică, iar fără TLS jetonul de organizator ar circula în clar. Backend-ul preferă `CF-Connecting-IP` pentru limita de ritm; fără Cloudflare în față, un client l-ar putea falsifica. |
| 46 | Căutare de precizie cu UWB (Nearby Interaction) pentru ultimii metri: distanță la centimetri și, unde telefonul o dă, direcție. Rezervă fără UWB: indicator din puterea semnalului Bluetooth. | Doar săgeata din GPS; UWB lăsat pentru după demo, ca în planul inițial. | La testul pe iPhone-uri reale, proprietarul a constatat că sub câțiva metri aplicația nu arată încotro e prietenul. Cauza e fizică: GPS-ul are eroare de 5–20 m, deci sub ea direcția din două poziții e zgomot, iar aplicația ascunde intenționat săgeata. Limite: merge doar cu aplicația deschisă pe ambele telefoane; pe iPhone 14 și mai noi, direcția cere asistența camerei. Jetonul de descoperire circulă doar criptat, în grup. |

### Limite cunoscute, acceptate în demo

- Releele Nostr publice văd adresa IP a telefoanelor care publică sub un `GroupTag`. Conținutul rămâne necitibil. Dispare la M5.
- Unele relee nu respectă expirarea; un pachet poate rămâne stocat peste 10 minute.
- Un cadru cu TTL mic, sosit primul, poate bloca prin deduplicare copia cu TTL mare. Moștenit din Bitchat.
- Un telefon cu ceasul greșit cu peste 120 de secunde nu e văzut.
- Orice membru al grupului poate trimite pachete în numele altui membru: cheia e comună și nimic nu autentifică expeditorul.
- Cine are o poză a codului QR poate citi și trimite pachete cât există grupul. Singura revocare e un grup nou.
- Lungimea blocului criptat arată tipul pachetului și lungimea numelui.
- Cu aplicația suspendată, nimic nu se citește de pe internet; pozițiile de pe internet sosesc la revenirea în față.
- Aglomerația numără doar telefoanele cu semnal care au acceptat raportarea. Un loc fără semnal apare gol, deși poate fi cel mai plin; rapoartele duse prin Bluetooth sunt în LATER.md.
- Rapoartele de aglomerație sunt anonime, deci pot fi inventate. Backend-ul limitează doar ritmul per adresă.
- Backend-ul vede adresa IP și, timp de 10 minute, șirul de celule al unui cod. Nu vede nume, grupuri sau poziții exacte.
- Codul de organizator dă drept de semnare a anunțurilor. Cine îl află poate trimite anunțuri până la schimbarea cheii publice din aplicație.

## 12 dec 2026 · Anunțuri și modul de organizator, după review

| # | Decizie | Respins | Motiv |
| --- | --- | --- | --- |
| 47 | Anunțurile deja semnalate (`announcementReceived`) și cele trimise de pe acest telefon se țin în starea salvată, ca listă de ID-uri cu ora expirării: cel mult 128, o intrare expirată iese la următoarea adăugare. Lista se scrie o singură dată pentru fiecare ID nou, nu la fiecare parte primită, și nu se scrie dacă nu s-a schimbat; o descărcare care aduce mai multe anunțuri noi face deci câte o scriere pentru fiecare (cel mult 32). Când lista e plină, pleacă intrările care expiră primele, niciodată cea abia adăugată. | Lista doar în memorie. | Vecinii retrimit anunțurile la 2 minute și la fiecare legătură nouă: după o relansare, fiecare anunț activ ar fi notificat din nou, iar organizatorul și-ar primi propriul anunț. 128 e de patru ori capacitatea depozitului de anunțuri (32). |
| 48 | Cât timp starea salvată nu poate fi citită, evenimentele de anunț așteaptă. Când citirea reușește, pleacă doar pentru anunțurile încă valabile care nu sunt în lista citită, apoi listele se unesc. | Evenimente emise imediat, cu lista goală. | Cu lista goală, un telefon relansat înainte de prima deblocare ar notifica din nou anunțuri văzute deja. |
| 49 | Deblocarea sau blocarea modului de organizator făcută cât timp starea salvată nu poate fi citită câștigă la citire și se salvează atunci. Restul stării citite (grup, acord de aglomerație, lista de anunțuri) se păstrează. | Starea citită înlocuiește tot ce e în memorie. | Altfel o deblocare care a răspuns „da” era anulată fără niciun semn, iar o blocare era întoarsă de codul salvat. |
| 50 | Un cod de organizator salvat care nu se potrivește cu cheia configurată (lipsă sau alta) se păstrează; modul de organizator rămâne oprit, iar jurnalul spune asta fără cod. Doar `lockOrganizer()` șterge codul. | Ștergerea codului la prima pornire fără potrivire. | O singură pornire a unui build fără cheie ar fi șters codul, iar organizatorul ar fi trebuit să-l introducă din nou. |
| 51 | Fluxul `events` păstrează pentru fiecare cititor ultimele 128 de evenimente neluate (de două ori capacitatea depozitului de anunțuri, plus un ping de la fiecare expeditor urmărit). | Tampon de 16; tampon nelimitat; trimitere care așteaptă cititorul. | O descărcare poate completa până la 32 de anunțuri dintr-odată; cu 16, cele mai vechi se pierdeau, iar cu decizia 47 pentru totdeauna. Un tampon nelimitat poate crește fără margine cu un cititor abandonat, iar așteptarea cititorului ar bloca motorul. |
| 52 | „Ne vedem aici”: un singur punct de întâlnire pe grup, pus de orice membru și văzut de toți. Câștigă ultima scriere (după `setAt`, apoi după ID-ul celui care l-a pus); ștergerea e o înregistrare cu steag, păstrată și retrimisă până expiră, ca o copie veche să nu revină. Punctul expiră la 6 ore după punere. Orice membru îl poate retrimite, ca să-l primească cei intrați mai târziu sau ieșiți din rază. Coordonata călătorește doar în sarcina de grup criptată cu cheia grupului (tip de cadru `0x14`), ca o poziție. | Un punct pe membru; un punct ținut de server; ștergere prin simpla dispariție a înregistrării; punct fără expirare. | Un singur punct simplifică harta și conflictele. Ultima scriere plus ștergerea păstrată dau aceeași stare pe toate telefoanele, în orice ordine ar sosi pachetele. Fără server, nimeni în afară de grup nu află locul, iar regula „nicio poziție în clar nu părăsește telefonul” rămâne întreagă. Membrii grupului au încredere egală (cheie comună), deci nu cerem ca retrimițătorul să fie cel care a pus punctul. |

## 12 dec 2026 · Drop Sync

Numărul intrării a fost ales peste cele folosite pe ramurile deschise (53, 54, 56); la unire se poate renumerota.

| # | Decizie | Respins | Motiv |
| --- | --- | --- | --- |
| 57 | Drop Sync: un mesaj semnat (`0x31`) poartă ora exactă de aprindere (`fireAt`, ms, ceasul telefonului care trimite), nu „acum”. Îl poate trimite organizatorul, cu cheia lui, sau un DJ ori artist cu acordul lui: organizatorul semnează un permis (`0x32`) pentru o cheie de DJ, valabil 10 minute–48 de ore, dat DJ-ului ca un cod `ffdj1:` (QR). Telefonul sare un drop primit la peste 1 s după `fireAt`, păstrează cel puțin 3 s între drop-uri și nu clipește niciodată (culoare fixă sau tranziție lentă). Mesajele merg doar prin Bluetooth, cu cheie de conținut ca anunțurile, și sunt retransmise cu rezerva de TTL a mesajelor urgente. | Drop nesemnat, pe care îl poate trimite oricine; codul de organizator dat DJ-ului; permisul în același cadru cu drop-ul (două semnături și o cheie nu încap în 180 de octeți); trimitere „aprinde-te acum”. | Un drop aprinde lanterna și ecranul tuturor: fără semnătură, oricine ar putea porni drop-uri unul după altul (risc de epilepsie). Codul de organizator ar da DJ-ului și anunțurile și locurile. Ora fixă face ca telefonii să se aprindă împreună chiar dacă mesajul ajunge cu întârzieri diferite. |
| 58 | Corecția de ceas pentru Drop Sync: un NTP simplificat, fără server și fără lider. Fiecare telefon își întreabă vecinii (cadru `0x33`, doar pe legătura directă, ttl 0) de două ori la fiecare ~10–15 s, păstrează proba cu cea mai mică întârziere dus-întors (sub 250 ms) și își mută decalajul cu mediana dintre 0 și decalajele vecinilor, limitat la ±5 s. Toate orele din drop-uri sunt în acest „timp al rețelei”; SDK-ul le dă aplicației în ceasul telefonului. | Un telefon de referință (DJ-ul sau organizatorul) de la care se propagă ora; sincronizare doar la primirea drop-ului; fără limită de corecție. | Fără lider nu e nevoie de alegere sau de semnătură, iar mediana face ca un singur vecin care minte să nu poată muta singur ora unui telefon. Ceasurile sunt deja puse de rețea cât a fost semnal, deci trebuie doar o corecție fină; limita de 5 s ține un atacator departe de regula de 120 s a mesh-ului. |
