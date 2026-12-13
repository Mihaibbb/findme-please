# Teste pe telefoane

Pașii prin care se verifică fiecare criteriu de trecere pe iPhone-uri reale. Tot ce e aici e „de verificat pe telefon”: nimic din acest document nu e acoperit de testele automate.

## Înainte de orice test

### Ce trebuie pregătit

- Două iPhone-uri cu iOS 17 sau mai nou pentru Testele 1–7, 11, 13 și 14. Testul 10 cere un iPhone legat prin cablu la Mac. Trei pentru Testele 8, 9, 12 și 22 (M2, lanțul de salturi, anunțul la două salturi). Cinci pentru Testul 15 (M3). Testele 16–24 spun la început câte telefoane cer; unele cer și Mac-ul cu `Tools/ffnode`.
- Internet pe telefoane (Wi-Fi sau date mobile) pentru Testele 7–11. Testele 8 și 9 cer un telefon fără semnal, pe care îl faci din modul avion.
- Un ceas sau un cronometru, și o hârtie sau o notiță pentru cifrele cerute.
- Pentru Testele 16–24: cheia API a serverului, cheia publică de organizator și codul de organizator. Nu sunt în depozit și nu se scriu în acest document; vezi începutul secțiunii „Funcții cu server”.
- Un cablu de date pentru fiecare telefon. Un cablu doar de încărcare nu e văzut de Mac.
- Discul Kingston rămâne conectat pe tot parcursul. Proiectul și Xcode sunt pe el.

### Pregătirea unui telefon, o singură dată

1. Conectează telefonul la Mac, deblochează-l și apasă **Trust**.
2. Pornește **Settings → Privacy & Security → Developer Mode**. Telefonul repornește; confirmă după repornire.
3. Spune-mi că e conectat. Îl împerechez cu Xcode și instalez aplicația din linia de comandă.
4. La prima pornire a aplicației, iOS refuză un dezvoltator necunoscut. Deschide **Settings → General → VPN & Device Management**, alege profilul de dezvoltator și apasă **Trust**. Telefonul are nevoie de internet în acest moment.

### Limite ale contului gratuit

- Aplicația expiră la 7 zile de la instalare. Reinstalează cu o zi înainte de o demonstrație.
- Cel mult 3 aplicații instalate astfel pe un telefon.

### Reguli în timpul testelor

- **Nu închide aplicația din comutatorul de aplicații** (gestul de „aruncat în sus”). iOS nu o mai repornește pentru Bluetooth până la următoarea deschidere manuală.
- Bluetooth-ul rămâne pornit din **Settings**, nu doar din Control Center. Butonul din Control Center doar deconectează accesoriile până a doua zi.
- Ora telefonului rămâne pe **Set Automatically**. Un telefon cu ceasul greșit cu peste două minute nu e văzut de celelalte.
- Low Power Mode oprit pe ambele telefoane la primul test. Se poate repeta apoi cu el pornit.

### Dacă un test pică

Deschide ecranul de diagnostic (în colțul din stânga sus, **Mai multe** → **Diagnostic**, cu pictograma stetoscop), apasă **Copiază** pe **ambele** telefoane și trimite-mi cele două texte, împreună cu numărul testului și pasul la care s-a oprit. Raportul nu conține poziții.

## M1 · Bluetooth direct

**Criteriu:** poziția ajunge în sub 10 secunde la 20 m, cu un telefon blocat în buzunar.

Telefoanele se numesc mai jos **A** (cel care caută, ținut în mână) și **B** (prietenul, cel din buzunar).

### Pregătire

1. Pe A și pe B: deschide aplicația și scrie un nume.
2. Acceptă permisiunile când apar: Bluetooth, locație („Allow While Using App”), cameră pe telefonul care scanează. Dacă iOS întreabă mai târziu de „Always Allow”, acceptă.
3. Pe A: **Creează un grup**. Apare un cod QR.
4. Pe B: **Scanează un cod** și îndreaptă camera spre A.
5. Ieși afară, sub cer liber. În interior GPS-ul e slab și distanța afișată nu spune nimic.

### Testul 1 · Împerechere și prima poziție

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Ții telefoanele la 1–2 m, ambele cu aplicația deschisă | În cel mult 15 secunde, fiecare îl vede pe celălalt în listă, cu numele corect |
| 2 | Pe A, apeși pe numele lui B în panoul de jos, apoi pe **Busolă** | Ecranul cu săgeată, distanța în metri și vechimea („Actualizat: acum 2 s”) |
| 3 | Aștepți 30 de secunde | Vechimea nu trece de 10 secunde |
| 4 | Deschizi diagnosticul pe A | Cel puțin o legătură, cu „scriere” de 100 B sau mai mult (rândul arată de exemplu „-60 dBm · scriere 512 B”) |

Notează limita de scriere de la pasul 4. Dacă e sub 100, spune-mi: cadrele nu mai încap și trebuie schimbat ceva.

### Testul 2 · Criteriul M1

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: blochezi ecranul și îl pui în buzunar | — |
| 2 | A: rămâi pe ecranul cu săgeata lui B și te îndepărtezi la 20 m (circa 25 de pași mari), cu vedere directă | Distanța crește spre 20 m |
| 3 | Stai pe loc 2 minute și urmărești vechimea | **Vechimea nu depășește 10 secunde niciodată** |
| 4 | Persoana cu B se întoarce cu spatele, cu telefonul în buzunarul din spate (corpul între telefoane) | Vechimea rămâne sub 10 secunde |
| 5 | Persoana cu B merge 20 de pași într-o parte | Săgeata se rotește spre noua poziție în cel mult 10 secunde |

Testul trece dacă pașii 3, 4 și 5 trec. Dacă 3 trece și 4 nu, notează distanța la care 4 începe să treacă.

### Testul 3 · Fără rețea

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: pornești modul avion, apoi **repornești Bluetooth-ul** din Settings | — |
| 2 | Repeți Testul 2, pașii 1–3 | Același rezultat |

### Testul 4 · Telefon nemișcat mult timp

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: blocat, pus pe o bancă, la 5–10 m de A | — |
| 2 | A: rămâi pe ecranul cu săgeata 10 minute | Vechimea rămâne sub 10 secunde tot timpul |

Acest test prinde cazul în care iOS oprește actualizările de locație ale unui telefon care nu se mișcă.

### Testul 5 · Pierdere și regăsire

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B rămâne blocat în buzunar; A se îndepărtează până când vechimea trece de 1 minut | Notează distanța la care s-a pierdut legătura |
| 2 | A se întoarce spre B | Notează distanța și timpul după care vechimea revine sub 10 secunde |

Nu are prag de trecere. Cifrele arată raza reală și cât durează reconectarea.

### Testul 6 · Ambele telefoane blocate (informativ)

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | A și B la 5 m, ambele blocate, 5 minute | — |
| 2 | Deblochezi A și te uiți la vechime în primele 3 secunde | Notează valoarea |

Nu are prag de trecere. Două iPhone-uri blocate țin o legătură deja făcută, dar se descoperă greu dacă o pierd.

### Ce îmi trimiți după M1

- Pentru fiecare test: a trecut sau nu, și la ce pas.
- Limita de scriere din Testul 1.
- Distanțele și timpii din Testul 5.
- Modelele și versiunile de iOS ale celor două telefoane.
- Dacă ceva a picat: rapoartele de diagnostic de pe ambele telefoane.

## Cum arată un prieten în aplicație

Textele de mai jos apar în toate testele care urmează. Le descriu o singură dată.

- **Panoul de jos, „Persoane”:** sus scrie **Persoane** și câți prieteni sunt („4 prieteni”). Dacă telefonul are server (Testul 16), sus apare în loc un comutator **Persoane** | **Locuri**. Fiecare prieten e un rând: un cerc cu inițialele, numele și „distanță · acum 4 s”. Dacă poziția nu mai e în direct, sub ele scrie „poziție de acum câteva minute” sau „poziție veche”, iar cercul devine gri cu contur punctat. Panoul arată primele două rânduri; dacă sunt mai mulți prieteni, apare **Arată toată lista**, iar mânerul de deasupra panoului face același lucru (după deschidere, mânerul și butonul sunt **Arată doar începutul listei**).
- **Fișa prietenului:** apeși pe rândul lui. Fișa ia locul panoului; cu **Închide** (X) panoul revine. Apar numele, „distanță · acum 4 s”, **Poziție în direct** (sau „de acum câteva minute”, sau „veche, prietenul s-ar putea să fi plecat”), **Primită prin Bluetooth**, **Primită prin internet** sau **Primită prin alt telefon**, plus butonul **Busolă**, singura acțiune asupra unui prieten.
- **Ecranul Busolă:** săgeata, distanța și rândurile **Poziție**, **Actualizat**, **Primită prin** (cu valoarea Bluetooth, internet sau alt telefon) și **Precizie**.
- **Un prieten al cărui nume n-a sosit încă:** în panou și în listă scrie **Prieten**. Într-un ping scrie **Un prieten**.
- **Un prieten fără poziție încă:** în panou scrie „așteptăm poziția”.
- **Ecranul de diagnostic:** **Mai multe** → **Diagnostic**. Îl închizi cu **Gata**. Rândurile folosite în teste: **Internet**, **Legături deschise**, **Partajare**, **Etichetă grup**, **Primite**, **Retransmise**, **Ultimul cadru Bluetooth**, **Ultimul pachet internet**, **Ultima publicare internet**, **Ultima eroare internet**, și secțiunea **Jurnal**.

Vechimea: sub un minut e „în direct”, până la 10 minute „de acum câteva minute”, apoi „veche”.

## M2 · Internet și punte

**Criteriu:** un telefon în mod avion (cu Bluetooth pornit) e văzut, prin al doilea telefon care are semnal, de un al treilea telefon aflat departe sau cu Bluetooth oprit. Al treilea telefon trebuie să arate **Primită prin alt telefon**.

Pe internet, un telefon își trimite poziția la 20 de secunde sau când s-a mișcat cu peste 20 m. O vechime de până spre 20 de secunde pe internet e deci normală; pe Bluetooth e sub 10.

### Testul 7 · Doar internet

Telefoanele se numesc **A** (cel care se uită) și **B** (prietenul). Împerecheați-le întâi ca la M1, pașii 1–4 din „Pregătire”, cu telefoanele lângă voi. Amândouă au semnal și aplicația deschisă.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B pleacă într-un loc unde Bluetooth-ul nu ajunge la A: altă clădire sau mult dincolo de distanța notată la Testul 5, fără vedere directă | — |
| 2 | Pe A, deschizi **Mai multe** → **Diagnostic** | **Legături deschise: 0**. **Internet: da** (poate rămâne „nu” circa 20 de secunde după pornire, până la prima publicare) |
| 3 | Te uiți la panoul de jos al lui A | B apare. Notează în cât timp |
| 4 | Apeși pe B | **Primită prin internet**, distanță în metri și vechime |
| 5 | Aștepți 2 minute | Vechimea urcă spre 20 de secunde și coboară din nou. B nu dispare |
| 6 | Dacă B apare cu **Prieten** | Numele corect apare după cel mult un minut. E normal: numele pleacă mai rar decât poziția |
| 7 | B merge 50 m într-o direcție | Distanța și săgeata se schimbă. Notează în cât timp |
| 8 | Pe A, blochezi ecranul 1 minut, apoi îl deblochezi | Poziția lui B se actualizează după deblocare. Cât A e blocat, nu se citește nimic de pe internet; asta e limita acceptată, nu o greșeală. Notează în cât timp |

Cifrele de la pașii 3, 7 și 8 nu au prag de trecere; notează-le. Măsurat cu un iPhone și un Mac, pe internet: prietenul a apărut în 5 s.

Testul trece dacă pașii 3, 4, 5 și 7 trec.

#### Varianta cu Bluetooth oprit

Aceeași probă, dar cu B lângă A și cu Bluetooth-ul lui B oprit din **Settings**.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: oprești Bluetooth-ul din **Settings** | Pe B apare sus bannerul portocaliu **Bluetooth-ul e oprit. Pornește-l din Configurări (Settings) sau din Control Center.** E normal în acest test |
| 2 | Repeți pașii 3–5 de mai sus | B apare la A cu **Primită prin internet** |

Pe un telefon real nu s-a încercat până acum internetul cu Bluetooth oprit. Dacă B nu apare deloc, notează asta și trimite-mi rapoartele de diagnostic.

### Testul 8 · Puntea

Trei telefoane, toate în același grup. Împerecheați-le ca la M1: unul creează grupul, celelalte două scanează, cu telefoanele lângă voi. Abia apoi le pregătiți așa:

- **A:** telefonul fără semnal. Mod avion pornit, apoi Bluetooth-ul pornit din **Settings**. Wi-Fi-ul rămâne oprit.
- **B:** puntea. Are semnal, Bluetooth pornit, **aplicația deschisă și ecranul aprins**. Stă lângă A, la 1–2 m. Planul cere asta: o punte blocată nu e garantată, fiindcă două iPhone-uri blocate se descoperă greu.
- **C:** cel care se uită. Are semnal. **Bluetooth-ul oprit din Settings.** Dacă îl lași pornit, poziția ar putea ajunge direct prin Bluetooth și testul nu dovedește nimic. Stă în altă încăpere, sau mai departe.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe C, te uiți la ecran | Bannerul **Bluetooth-ul e oprit…**: e normal. B apare cu **Primită prin internet** |
| 2 | Pe B, deschizi **Mai multe** → **Diagnostic** | **Legături deschise: 1**. **Internet: da** |
| 3 | Pe C, aștepți să apară A | A apare în panou. Notează în cât timp |
| 4 | Pe C, apeși pe A | **Primită prin alt telefon** |
| 5 | Pe B, la diagnostic, te uiți la **Primite** și la **Ultima publicare internet** | **Primite** crește, iar **Ultima publicare internet** are o valoare recentă |
| 6 | Pe A, te uiți în panou | B apare cu **Primită prin Bluetooth**. C nu are poziție nouă (poate apărea cu „așteptăm poziția” sau cu o poziție veche). Puntea urcă doar spre internet: A nu primește nimic de pe internet. E limita acceptată, nu o greșeală |
| 7 | Controlul: A se îndepărtează de B, dincolo de raza notată la Testul 5 | Pe C, vechimea lui A crește și nu mai scade; după un minut scrie „de acum câteva minute”. Asta arată că B era cel care ducea poziția |
| 8 | A se întoarce lângă B | Pe C, vechimea lui A scade din nou, tot cu **Primită prin alt telefon** |

Pe C, vechimea lui A poate fi mai mare decât pe Bluetooth: puntea urcă cel mult o poziție la 10 secunde pentru același telefon. Măsurat cu un Mac fără internet și un iPhone punte: poziția a fost văzută în 5 s.

Testul trece dacă la pașii 3 și 4 apare A cu **Primită prin alt telefon** și dacă pasul 7 arată că vechimea lui A crește când B nu-l mai aude. Timpul de la pasul 3 nu are prag; notează-l.

Dacă la pasul 4 scrie **Primită prin Bluetooth**, Bluetooth-ul lui C nu era cu adevărat oprit. Dacă scrie **Primită prin internet**, A nu era în mod avion.

### Testul 9 · Puntea din alt grup

Aceeași aranjare ca la Testul 8, cu o schimbare: **B nu e în grupul lui A și C.** Puntea trebuie să ducă pachetele chiar dacă telefonul nu le poate citi.

Pregătire: A creează un grup și C îl scanează (cu Bluetooth-ul lui C pornit, lângă A). Apoi C își oprește Bluetooth-ul. B nu scanează nimic: își face propriul grup, singur.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Dacă B era în grupul lui A: pe B, **Mai multe** → **Părăsește grupul** → **Părăsește grupul** în fereastra de confirmare. Apoi **Creează un grup** și **Gata** | B e într-un grup nou, singur. În panou: **Așteptăm poziția prietenilor. Ține aplicația deschisă câteva secunde. Dacă cineva nu a intrat încă în grup, arată-i codul.** |
| 2 | A: mod avion, apoi Bluetooth pornit. A stă lângă B. B are semnal, aplicația deschisă, ecranul aprins | — |
| 3 | Pe C, aștepți să apară A | A apare cu **Primită prin alt telefon**. Notează în cât timp |
| 4 | Pe B, te uiți în panou și pe hartă | B nu-i vede pe A și pe C: panoul rămâne cu mesajul de la pasul 1, iar pe hartă nu e nimeni în afară de **Tu** |
| 5 | Pe B și pe A, deschizi **Diagnostic** și compari **Etichetă grup** | Sunt diferite |
| 6 | Pe B, la **Diagnostic**, urmărești **Primite**, **Ultimul cadru Bluetooth** și **Ultima publicare internet**, cât A e lângă el | **Primite** crește, **Ultimul cadru Bluetooth** e recent și **Ultima publicare internet** e recentă: B aude cadrele lui A și le urcă, deși nu le poate citi |

Testul trece dacă pașii 3 și 4 trec. Măsurat cu un iPhone într-un alt grup: poziția unui nod a fost văzută de un al treilea în 5 s, iar telefonul nu a putut citi pachetele.

### Ce îmi trimiți după M2

- Pentru Testele 7, 8 și 9: a trecut sau nu, și la ce pas.
- Timpii din Testul 7 (pașii 3, 7 și 8), din Testul 8 (pasul 3) și din Testul 9 (pasul 3).
- Dacă numele prietenului a apărut târziu pe internet: cât a întârziat.
- Dacă ceva a picat: rapoartele de diagnostic de pe toate telefoanele implicate, cu numărul testului.

## M3 · Ping primit și pauza

Planul nu fixează praguri pentru aceste două funcții. Testele spun ce trebuie să se vadă; timpii îi notezi.

### Testul 10 · Ping primit

Aplicația nu mai trimite pinguri (decizia 52, a proprietarului, 12 dec 2026), deci le trimite Mac-ul cu `--ping-every`. Varianta cu două iPhone-uri nu se mai poate face: niciun telefon nu mai poate trimite.

**Mac-ul** trimite, **B** (telefonul) primește. Grupul îl creează Mac-ul, iar B intră în el. Numele nodului vine din `--name`; mai jos e `MacNode`, iar bannerul de pe B scrie **MacNode te caută**. `--ping-every N` trimite un ping la fiecare N secunde către toți prietenii pe care îi cunoaște, primul după N secunde, în trei copii la 1,5 s. Nu trimite nimic până nu apare linia `"event":"friend"` pentru B; fiecare ping trimis apare ca linie `"event":"pingSent"`. La B, notificările trebuie să fie permise: **Settings → Notifications → FindMe**. În aplicație le vezi la **Mai multe** → **Permisiuni**, rândul **Notificări**: **Notificările sunt permise.**

Cum ajunge B în grupul Mac-ului. Nodul nu afișează un cod QR, ci invitația ca text, așa că B intră cu un argument de lansare, prin cablu. Merge doar cu un build de depanare, instalat din Xcode, și cu telefonul deblocat:

1. Pe Mac, pornești nodul cu comanda din varianta pe care o faci. La prima pornire apare linia `"event":"invite"`, cu textul invitației (`ffk1:...`). Fișierul din `--state` ține grupul, deci la pornirile următoare nodul rămâne în același grup și B nu trebuie să intre din nou.
2. Tot pe Mac, în alt terminal, pornești aplicația pe B cu invitația. Identificatorul telefonului îl dă `xcrun devicectl list devices`:

```sh
xcrun devicectl device process launch --terminate-existing \
  --device <identificator> app.findme.FriendFinderDemo -- \
  -FFAutoLeave YES -FFAutoName B -FFAutoJoin "<invitație>" -FFAutoStart YES
```

Invitația și fișierul de stare conțin cheia grupului. E un grup de probă: nu-l folosi pentru altceva și nu pune fișierul în depozit.

#### Pe Bluetooth

B în mod avion, cu Bluetooth-ul pornit din **Settings**, la 5 m de Mac. Nu există altă cale decât Bluetooth. Pe Mac:

```sh
cd Tools/ffnode
swift run ffnode run --name MacNode --create --state /tmp/findme-ping.json --ping-every 30 --duration 600
```

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pornești nodul, bagi B în grup cum scrie mai sus și aștepți linia `"event":"friend"` pentru B | Linia `friend`. După 30 de secunde, linia `"event":"pingSent"` cu `"friends":1` |
| 2 | Pe B, cu aplicația deschisă pe hartă | B vibrează scurt. Sus apare un banner cu **MacNode te caută** și butonul **Arată-mi unde e**. Poate apărea și bannerul iOS al notificării, cu sunet: e normal. Notează în cât timp a sosit |
| 3 | Pe B, aștepți fără să atingi | Bannerul dispare singur după circa 20 de secunde |
| 4 | La următorul ping (30 de secunde mai târziu), pe B apeși **Arată-mi unde e** | Se deschide ecranul **Busolă** al lui MacNode |
| 5 | La următorul ping, pe B apeși **X** de pe banner (**Închide**) | Bannerul se închide |
| 6 | B: aștepți cel puțin 20 de secunde de la ultimul ping, blochezi ecranul. La următorul ping | Pe ecranul blocat al lui B apare o notificare cu titlul **MacNode te caută** și textul **Deschide FindMe ca să vezi încotro e.**, cu sunet. Notează în cât timp |
| 7 | Pe B, apeși pe notificare | Aplicația se deschide direct pe **Busolă**, la MacNode |
| 8 | Oprești nodul (Ctrl-C) și îl pornești fără `--create`, cu `--ping-every 12` (`swift run ffnode run --name MacNode --state /tmp/findme-ping.json --ping-every 12 --duration 300`). B: blochezi din nou. Aștepți două pinguri, la 12 secunde unul de altul | O singură notificare: pentru același prieten se trimite cel mult una la 20 de secunde |
| 9 | Pe B, **Mai multe** → **Diagnostic** → **Jurnal** | Câte o linie „ping received” pentru fiecare ping trimis de Mac (câte o linie `pingSent`), nu câte trei. Un ping pleacă în trei copii, dar B afișează unul |
| 10 | Pe B, **Mai multe** → **Pauză până apăs «Reia»**. Aștepți următorul ping, apoi apeși **Reia** | Pingul sosește și în pauză: banner **MacNode te caută**. Pauza îți ascunde poziția, nu oprește un ping primit |

La pasul 8, dacă a doua notificare apare totuși, spune-mi cât a trecut între pinguri.

#### Pe internet

Fără mod avion. B își oprește Bluetooth-ul din **Settings**, sau stă departe de Mac, ca la Testul 7. Aplicația lui B rămâne **deschisă**. Pe Mac, doar internet:

```sh
cd Tools/ffnode
swift run ffnode run --name MacNode --state /tmp/findme-ping.json --internet nostr --no-bluetooth --ping-every 30 --duration 600
```

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Aștepți primul ping al nodului (la 30 de secunde, după linia `"event":"friend"` pentru B) | La B: vibrație și bannerul **MacNode te caută**. Notează în cât timp. Măsurat cu un iPhone și un Mac: 1–5 s |
| 2 | B: blochezi ecranul. La următorul ping | Fără prag. Cu aplicația suspendată nu se citește nimic de pe internet, deci notificarea poate să nu vină cât ecranul e blocat. Notează dacă vine |
| 3 | B: deblochezi și deschizi aplicația | Pingul poate apărea acum, cu întârziere. Notează dacă apare |
| 4 | Dacă apare un ping vechi, de acum câteva minute | E un cusur cunoscut al demo-ului: un ping vechi rămas pe server e livrat la repornire. Nu e un test picat |

#### Fără notificări

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: **Settings → Notifications → FindMe** → oprești notificările | — |
| 2 | Pe B, **Mai multe** → **Permisiuni** | Rândul **Notificări**: **Notificările sunt oprite. Vei vedea cine te caută doar cât ai aplicația deschisă.** |
| 3 | B: aplicația deschisă. La următorul ping | Bannerul din aplicație apare. Cu ecranul blocat nu apare nimic |

Testul 10 trece dacă pașii 1–7 de la Bluetooth și pasul 1 de la internet trec.

### Testul 11 · Pauza

**A** se uită, **B** pune pauză. Același grup, aplicațiile deschise, telefoanele lângă voi, pe Bluetooth.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe B, deschizi **Mai multe** | Secțiunea **Prietenii îți văd poziția**, cu **Pauză 15 minute**, **Pauză 1 oră** și **Pauză până apăs «Reia»** |
| 2 | Alegi **Pauză 15 minute** | Sus apare bannerul **Prietenii nu îți văd poziția acum**, cu „până la” și ora de sfârșit (peste 15 minute, ora locală), și butonul **Reia** |
| 3 | Pe B, deschizi **Mai multe** | Secțiunea s-a schimbat în **Prietenii nu îți văd poziția acum**, cu **Reia** |
| 4 | Pe B, **Mai multe** → **Diagnostic** | Rândul **Partajare: în pauză** |
| 5 | Pe A, te uiți în panou | B apare cu „a pus pauză”, fără distanță, cu cercul gri. Notează în cât timp |
| 6 | Pe A, apeși pe B | Fișa spune **B a pus pauză. Nu îți arată unde e până reia.** (cu numele lui B). B dispare de pe hartă și de pe radar |
| 7 | Pe A, apeși **Busolă** | Același text, cu o pictogramă de pauză. Nicio săgeată, nicio distanță |
| 8 | Nimic. Pingul primit în timpul pauzei se probează la Testul 10, pasul 10, pentru că telefoanele nu mai pot trimite pinguri | — |
| 9 | Pe B, apeși **Reia** | Bannerul dispare |
| 10 | Pe A, te uiți în panou | B revine cu distanță și vechime. Notează în cât timp |

Pauza cu timp, până la capăt:

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 11 | B alege din nou **Pauză 15 minute**, apoi blochează ecranul și îl pune în buzunar | — |
| 12 | A stă lângă el și se uită din când în când la B | B rămâne „a pus pauză” cât durează pauza |
| 13 | La ora scrisă în banner, deblochezi B | Bannerul a dispărut: pauza s-a terminat singură |
| 14 | Pe A, te uiți în panou | B apare din nou cu poziție. Notează în cât timp după ora de sfârșit |

Celelalte două feluri de pauză:

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 15 | B alege **Pauză 1 oră** | Bannerul are „până la” cu ora de peste o oră. Apeși **Reia** |
| 16 | B alege **Pauză până apăs «Reia»** | Bannerul **nu** are „până la”. Rămâne până apeși **Reia** |
| 17 | Pe internet: B stă departe de A, ca la Testul 7, și alege o pauză | Și acum A vede „a pus pauză”. Notează în cât timp |

Testul trece dacă pașii 2, 5, 6, 9 și 10 trec. Cifrele de la pașii 5, 10, 14 și 17 nu au prag de trecere.

### Ce îmi trimiți după Testele 10 și 11

- Pentru fiecare test: a trecut sau nu, și la ce pas.
- Timpii notați: ping pe Bluetooth (pașii 2 și 6), ping pe internet, apariția pauzei (pasul 5), reluarea (pașii 10 și 14), pauza pe internet (pasul 17).
- Dacă o notificare cu ecranul blocat nu a venit: spune dacă a fost pe Bluetooth sau pe internet.
- Dacă ceva a picat: rapoartele de diagnostic de pe ambele telefoane.

## Lanț de telefoane, repornire și baterie

Trei probe care nu cer un criteriu din plan. Testul 12 are praguri de trecere simple. Testele 13 și 14 sunt informative.

### Testul 12 · Mai multe salturi pe Bluetooth

Trei telefoane într-un lanț: **A** – **B** – **C**. Capetele (A și C) nu se aud între ele; B stă la mijloc și le aude pe amândouă. Niciun telefon nu are internet: toate în mod avion, cu Bluetooth-ul pornit din **Settings**, ca la Testul 3. Toate aplicațiile deschise și ecranele aprinse. Împerecheați-le înainte, ca la M1, cu telefoanele lângă voi.

Distanța dintre A și C trebuie să fie mai mare decât cea la care s-a pierdut legătura la Testul 5. B stă la jumătate, ca fiecare să fie în rază.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pregătire: B își oprește Bluetooth-ul. A și C rămân la distanța de mai sus, 2 minute | Pe A, vechimea lui C crește peste un minut (sau C nu apare). Pe C, la fel. Dacă se văd, sunt prea aproape: depărtează-i |
| 2 | B pornește Bluetooth-ul din **Settings** și stă la mijloc | — |
| 3 | Pe B, **Mai multe** → **Diagnostic** | **Legături deschise: 2** (poate dura câteva zeci de secunde) |
| 4 | Pe A și pe C, **Diagnostic** | **Legături deschise: 1** pe fiecare |
| 5 | Pe A, te uiți în panou | C apare cu vechime mică. Notează în cât timp |
| 6 | Pe A, apeși pe C | **Primită prin Bluetooth**. Poziția vine prin B, dar aplicația nu arată saltul și nu are etichetă pentru el |
| 7 | Pe B, la **Diagnostic**, te uiți la **Retransmise** | Crește cât timp A și C se văd |
| 8 | Pe C, te uiți la A | La fel: A apare cu **Primită prin Bluetooth** |
| 9 | B își oprește Bluetooth-ul | Vechimea lui C pe A crește și nu mai scade; după un minut scrie „de acum câteva minute” |
| 10 | B pornește Bluetooth-ul la loc | A și C se văd din nou. Notează în cât timp |

Testul trece dacă pașii 5, 6 și 8 trec, iar pașii 1 și 9 arată că fără B nu se văd. Cifrele de la pașii 5 și 10 nu au prag de trecere; trimite-mi-le.

Varianta informativă: la pasul 5, B are ecranul blocat și stă în buzunar. Dacă A și C nu se văd, notează asta. Două iPhone-uri blocate țin o legătură deja făcută, dar se descoperă greu dacă o pierd.

### Testul 13 · Relansare de către iOS și repornire (informativ)

Nu are prag de trecere. Spune ce se întâmplă.

Când aplicația stă mult în fundal, iOS o poate opri și o poate porni singur la loc, pentru Bluetooth sau locație. De asta nu o închizi din comutatorul de aplicații. Relansarea nu se poate provoca la comandă; o cauți după un timp lung.

**Relansare**

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | A și B în același grup, la 5–10 m. Notezi ora. Blochezi ambele și le lași în buzunar o oră (poți face testul în aceeași oră cu Testul 14) | — |
| 2 | Deblochezi A, fără să atingi altceva. Te uiți la vechimea lui B | Notează valoarea și cât durează până scade sub 10 secunde |
| 3 | Pe A, **Mai multe** → **Diagnostic** → **Jurnal**, primele rânduri | Orele din jurnal sunt în UTC (iarna, cu 2 ore mai puțin decât în România). Dacă primul rând e mai nou decât ora de la pasul 1, iOS a repornit aplicația în fundal. Dacă e de la pasul 1, nu a repornit-o |
| 4 | Pe A, te uiți la **Ultimul cadru Bluetooth** | Notează valoarea |

Jurnalul ține ultimele 200 de rânduri. Dacă nu poți spune din el, scrie „neconcludent”.

**Repornirea telefonului**

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | A și B în același grup, lângă voi, cu aplicația deschisă pe A | B apare la A |
| 2 | Repornești B. Nu-l deblochezi cu codul | Pe A, B nu mai e actualizat: vechimea crește. Starea grupului nu se poate citi înainte de prima deblocare, iar aplicația nu rulează încă |
| 3 | Deblochezi B cu codul, fără să deschizi aplicația. Aștepți 2 minute | Notează dacă B apare pe A. Nu știm încă ce se întâmplă |
| 4 | Pe B, deschizi aplicația | Se deschide pe hartă, în același grup, fără să ceară alt cod. B apare pe A. Notează în cât timp |

### Testul 14 · Baterie (informativ)

Nu are prag de trecere. Scopul e o cifră, ca să știm la ce să ne așteptăm.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | A și B în același grup, încărcate peste 80%, **Low Power Mode** oprit. A și B se văd | — |
| 2 | Pe A, notezi procentul bateriei și ora. La fel pe B | — |
| 3 | Blochezi ambele și le pui în buzunar o oră, la 5–10 m una de alta. Nu le deblochezi | — |
| 4 | După o oră, deblochezi A și notezi procentul. La fel pe B | Notează cât a scăzut |
| 5 | Pe A, **Settings → Battery** | Dacă **FindMe** apare în lista cu consumul pe aplicații, notează procentul |
| 6 | Pe A, te uiți la B în panou | B se vede, cu vechime mică |

Pentru comparație, poți nota cât scade într-o oră un iPhone de același fel, blocat, fără aplicația pornită. Nu e obligatoriu.

### Ce îmi trimiți după aceste trei probe

- Testul 12: a trecut sau nu, timpii de la pașii 5 și 10, și dacă varianta cu B blocat a mers.
- Testul 13: dacă aplicația a fost repornită de iOS (da, nu, neconcludent) și ce s-a văzut după repornirea telefonului.
- Testul 14: procentul de la început și de la sfârșit, pentru A și B, modelele telefoanelor și procentul din **Settings → Battery**, dacă apare.

## M3 · Cinci oameni într-un parc

**Criteriu:** cinci oameni care nu au văzut aplicația se găsesc într-un parc, fără explicații.

### Testul 15 · Scenariul sesiunii

Acesta e scenariul pentru cine conduce sesiunea. Cinci iPhone-uri instalate, cinci oameni care nu știu nimic despre aplicație. Tu nu explici. Tu observi și notezi.

#### Înainte să vină oamenii

- Aplicația instalată pe cele cinci telefoane, cu Developer Mode și încredere în profil (vezi „Pregătirea unui telefon”).
- Pe fiecare telefon, aplicația proaspăt instalată, ca să înceapă de la **Cum te cheamă?**. Dacă are deja un nume, șterge aplicația și instaleaz-o din nou.
- Toate au Bluetooth pornit din **Settings**, ora pe **Set Automatically**, **Low Power Mode** oprit, încărcate peste 80%, cu semnal.
- Un parc cu loc deschis, cu semnal, și cu cel puțin o zonă în care oamenii nu se văd între ei.
- Un cronometru și hârtie, sau notițe pe telefonul tău. Nu folosi unul dintre cele cinci telefoane.

#### Ce spui, doar atât

Dai fiecăruia un telefon deblocat, cu aplicația deschisă. Spui o singură frază:

> „Cu aplicația asta vă găsiți între voi.”

Apoi taci. Dacă te întreabă ceva, răspunzi: „Ce ți se pare logic?”. Notezi fiecare întrebare.

La începutul fazei 2 mai spui o singură frază, fără să arăți nimic pe ecran:

> „Acum răspândiți-vă prin parc, unde nu vă mai vedeți, și găsiți-vă.”

Nimic altceva. Nu arăți un buton. Nu spui ce înseamnă un text.

#### Faza 1 · Intrarea în grup

Ce ar trebui să se întâmple, ca să știi ce să urmărești. Nu le spune.

| Pas | Ce observi | Ce notezi |
| --- | --- | --- |
| 1 | Fiecare scrie un nume pe ecranul **Cum te cheamă?** și apasă **Continuă** | Cine se oprește aici și cât timp |
| 2 | Apare **Înainte să începem**, cu **Continuă**, apoi întrebările iOS despre Bluetooth, locație și notificări, și lista **Permisiuni** cu **Mai departe** | Ce răspunde fiecare la întrebările iOS. La locație: „Allow While Using App” sau „Allow Once”? Cine refuză ceva? Cine nu ajunge la **Mai departe**? |
| 3 | Apare **Alătură-te unui grup**, cu **Creează un grup**, **Scanează un cod** și textul de ajutor | Cine apasă pe care buton. Cine apasă **Scanează un cod** înainte să existe un grup |
| 4 | Unul creează grupul. Apare **Codul grupului**. Ceilalți patru scanează, pe rând | Cine creează. Câți scanează din prima încercare. Cine are nevoie de ajutor. Dacă cineva vede **Codul scanat nu este un cod de grup valid.** sau **Nu am putut intra în grup.** |
| 5 | Toți cinci ajung pe hartă. Dacă telefoanele au server (Testul 16), după intrarea în grup apare o fereastră **Ajuți la harta aglomerației?** | Cât a durat, de la prima ta frază până când toți cinci sunt în grup. La fereastra cu aglomerația: cine apasă **Pornește**, **Nu acum** sau X, și dacă o citește |

Dacă cineva e blocat și nu mai înaintează, ajută-l, dar scrie ora, persoana și exact ce i-ai spus. Asta e o intervenție.

#### Faza 2 · Găsirea

Răspândește-i. Din acest punct nu mai spui nimic.

| Pas | Ce observi | Ce notezi |
| --- | --- | --- |
| 1 | Ce fac cu telefonul: se uită pe hartă, pe panou, apasă pe un nume | Ce apasă primul. Cine ajunge la **Busolă**. Cine nu înțelege ce arată săgeata |
| 2 | Cine deschide **Mai multe**, alege o pauză, **Anunțuri**, **Locuri** sau **Părăsește grupul** | Cine și de ce |
| 3 | Un om ajunge lângă un prieten. Sub 10 m (sau sub precizia GPS-ului) pe fișă apare „sub 10 m”, iar pe **Busolă**: **… e aproape. Uită-te în jur.** | Cine vede acest text și dacă înțelege că trebuie să se uite în jur |
| 4 | Fiecare ajunge fizic la cel puțin un alt om | Pentru fiecare, cât a durat de la a doua frază până la întâlnire |
| 5 | Toți cinci ajung în același loc | Cât a durat până se adună toți cinci |

#### Ce îi întrebi la sfârșit

Pune întrebările pe rând, fără să sugerezi răspunsul. Notează răspunsurile cuvânt cu cuvânt.

1. „Ce ai crezut că face aplicația când ai deschis-o?”
2. „A fost ceva ce nu ai înțeles?”
3. „Ai văzut un buton sau un text pe care nu l-ai folosit? De ce?”
4. „Ai primit o notificare? Ai înțeles-o?”
5. „Ai fi folosit-o și fără mine?”

#### Cum se hotărăște dacă trece

Planul nu fixează un prag de timp. Testul trece dacă toți cinci au intrat în grup și s-au găsit în parc, fără alte explicații decât cele două fraze de mai sus. Dacă a trebuit să explici ceva, testul nu trece; ce a trebuit explicat e rezultatul cel mai util, deci scrie-l cu precizie.

Limite pe care să le știi dinainte, ca să nu le iei drept greșeli: prima poziție a unui prieten poate dura câteva secunde; pe internet vechimea poate urca spre 20 de secunde; numele unui prieten poate apărea cu **Prieten** până la un minut; harta pornește pe **Hartă** și trece singură pe **Radar** doar dacă internetul se pierde după ce a mers; două telefoane blocate se descoperă greu.

### Ce îmi trimiți după M3

- Pentru Testele 10 și 11: ce am cerut mai sus.
- Pentru Testul 15: notițele tale, pe faze, cu ora fiecărei intervenții și ce ai spus.
- Cât a durat intrarea în grup (faza 1, pasul 5), prima întâlnire și adunarea celor cinci.
- Răspunsurile la cele cinci întrebări de la sfârșit.
- Rapoartele de diagnostic de pe telefoanele celor care nu s-au găsit cu ceilalți, fiecare cu numele persoanei.
- Modelele și versiunile de iOS ale celor cinci telefoane.

## Funcții cu server: aglomerație, locuri, anunțuri, mod organizator

Testele 16–24 acoperă ce a intrat în aplicație după M3. Fiecare are la început câte telefoane cere. „Mac” înseamnă Mac-ul cu `Tools/ffnode`, care rulează motorul real ca un nod de test (vezi `Tools/ffnode/README.md`).

**Ce nu scrii niciodată în acest document și nu pui în depozit:** cheia API a serverului, cheia publică de organizator și codul de organizator. Nu sunt în depozit. Le ai de la proprietar (sau de la cine a instalat serverul: cheile stau pe mașină, în `/opt/findme/backend/deploy/.env`; codul de organizator e doar la el). Mai jos apar ca `<CHEIE_API>`, `<CHEIE_PUBLICĂ>` și `<COD_ORGANIZATOR>`. Adresa serverului nu e secretă: `https://findme-nibiru.duckdns.org` (din `docs/NEXT_STEPS.md`, pasul 6). Serverul găzduit pornește cu `FF_MIN_COUNT=1`.

În comenzile `ffnode`, nu scrie secretele direct. Pune-le întâi în variabile, în terminal:

```sh
read -rs FF_KEY      # lipești cheia API, apeși Enter
read -rs FF_COD      # lipești codul de organizator, apeși Enter
```

Apoi folosești `"$FF_KEY"` și `"$FF_COD"`. Atenție: cât rulează comanda, valorile se văd în lista de procese a Mac-ului tău. E acceptabil pe propriul Mac. Nu rula așa pe un calculator comun.

Coordonatele `<LAT>` și `<LON>` sunt ale locului unde stă telefonul: deschide Maps pe Mac, apasă pe locul tău și copiază coordonatele. Nodurile de pe Mac raportează acolo; telefonul vede numai ce e în jur de 1 km de el.

### Testul 16 · Pregătirea telefonului pentru server

**Telefoane:** 1 (și Mac-ul, pentru verificarea de la pasul 1).

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe Mac, verifici valorile înainte de a construi aplicația: `cd Tools/ffnode`, apoi `swift run ffnode run --name Verificare --create --no-bluetooth --backend https://findme-nibiru.duckdns.org --backend-key "$FF_KEY" --organizer-pubkey <CHEIE_PUBLICĂ> --duration 15` | Prima linie JSON, `"event":"started"`, are `"crowdAvailable":true`, `"venueAvailable":true` și `"announcementsAvailable":true`. Dacă cheia publică nu are 64 de caractere hexazecimale, comanda se oprește cu o eroare de utilizare, înainte să pornească |
| 2 | Copiezi `FriendFinderDemo/Config/Local.xcconfig.example` în `FriendFinderDemo/Config/Local.xcconfig` (dacă nu există), cu `DEVELOPMENT_TEAM` completat. Adaugi, fără să scrii „//” întreg: `FF_BACKEND_URL = https:/$()/findme-nibiru.duckdns.org`, `FF_BACKEND_KEY = <CHEIE_API>` și `FF_ORGANIZER_PUBKEY = <CHEIE_PUBLICĂ>` | Fișierul e ignorat de Git (nu apare în `git status`). Nu-l trimite nimănui |
| 3 | Reinstalezi aplicația pe telefon ca la „Pregătirea unui telefon”, pasul 3. Creezi un grup | Pe hartă apare ecranul principal |
| 4 | Deschizi **Mai multe** | Apar rândurile **Anunțuri**, **Aglomerație** (cu comutator), **Numărare anonimă: oprită** și **Organizator**. Panoul de jos are, sus, comutatorul cu două părți **Persoane** și **Locuri** |
| 5 | **Mai multe** → **Diagnostic** | **Internet: da** (poate dura circa 20 de secunde după pornire) și **Ultima publicare internet** cu o valoare recentă. Nicio **Ultima eroare internet**. Dacă apare una, cheia API sau adresa sunt greșite: notează textul din roșu |

Cele două variante de mai jos cer să reconstruiești aplicația cu o valoare goală. Fă-le pe un al doilea telefon sau pe același, apoi pune valorile la loc.

| Varianta | Cum o faci | Ce trebuie să vezi |
| --- | --- | --- |
| Fără server | `FF_BACKEND_URL` gol, `FF_ORGANIZER_PUBKEY` completat | **Mai multe** nu are **Aglomerație** și nici **Numărare anonimă**. Panoul de jos are doar titlul **Persoane**. **Anunțuri** și **Organizator** rămân. În modul organizator, după deblocare, fila **Panou** spune **Această versiune a aplicației nu are server, iar cifrele și locurile au nevoie de el. Anunțurile merg și fără server, din telefon în telefon.** |
| Fără cheie de organizator | `FF_ORGANIZER_PUBKEY` gol | **Mai multe** nu are **Anunțuri**. **Organizator** deschide **Indisponibil în această versiune**, cu textul **Această versiune a aplicației nu are configurată o cheie de organizator, așa că modul organizator nu poate fi deschis.** |

Pe telefon nu există un indicator care să spună „sunt conectat la serverul X”. Singurele semne sunt cele de mai sus și ecranul de diagnostic.

Testul trece dacă pașii 4 și 5 trec și cele două variante se văd ca în tabel.

### Testul 17 · Acordul pentru aglomerație

**Telefoane:** 1, plus Mac-ul (sau un al doilea telefon cu modul organizator deblocat, vezi mai jos). Telefonul are server (Testul 16). Locația permisă, afară, cu GPS.

Pe Mac pornești un observator. Nu se numără pe el însuși, deoarece nu are `--crowd-share`:

```sh
cd Tools/ffnode
swift run ffnode run --name Observator --create --no-bluetooth \
  --backend https://findme-nibiru.duckdns.org --backend-key "$FF_KEY" \
  --lat <LAT> --lon <LON> --duration 1200
```

El scrie, la fiecare 30 de secunde, o linie `"event":"crowd"` cu `total`: câți telefoane sunt numărate în jurul lui. Fără modul Mac, folosești modul organizator al telefonului (Testul 18): fila **Panou**, **telefoane active** (se reîmprospătează la 30 de secunde sau tragi în jos).

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Aplicație proaspăt instalată, cu server. Treci de nume și de permisiuni. Creezi un grup | Apare o fereastră **Ajuți la harta aglomerației?**, cu textul „Dacă pornești, telefonul tău e numărat anonim pe harta aglomerației…”, caseta **Ce pleacă din telefon** („Zona de aproximativ 50 m în care ești și un cod aleatoriu care se schimbă la 10 minute; fără nume, fără grup, fără poziție exactă.”), fraza **Numărarea e opțională și rămâne oprită până o pornești.** și, mai mic, că și cu numărarea oprită aplicația întreabă serverul cât de aglomerat e în jur. Butoane: **Pornește**, **Nu acum**, și X (**Închide**) |
| 2 | Alegi **Nu acum** | Fereastra se închide. **Mai multe** arată **Numărare anonimă: oprită** |
| 3 | Aștepți 3 minute. Te uiți la Observator | `total` nu crește din cauza telefonului. Cu numărarea oprită, telefonul nu e numărat. (Dacă folosești panoul organizator: **telefoane active** nu crește) |
| 4 | Închizi complet aplicația (aici ai voie, glisând-o din comutatorul de aplicații) și o deschizi iar | Fereastra de la pasul 1 nu mai apare singură. Se deschide doar din meniu |
| 5 | **Mai multe** → **Numărare anonimă: oprită** | Aceeași fereastră. Alegi **Pornește** |
| 6 | **Mai multe** | Rândul scrie **Numărare anonimă: pornită** |
| 7 | Aștepți, cu aplicația deschisă, 2 minute | Pe Mac, `total` crește cu 1. Notează în cât timp. Cât stai pe loc, telefonul raportează o dată pe minut |
| 8 | **Mai multe** → **Numărare anonimă: pornită** | Fereastra spune **Numărarea e pornită. Telefonul tău e numărat anonim.**, cu butoanele **Oprește** și **Las-o pornită** |
| 9 | Alegi **Oprește**, apoi te uiți la Observator | Rândul din meniu scrie iar **Numărare anonimă: oprită**. Pe Mac, `total` scade cu 1 după ce expiră ultimul raport: serverul ține un telefon numărat până la 180 de secunde de la ultimul lui raport. Notează în cât timp |
| 10 | **Mai multe** → **Permisiuni** | Rândul **Aglomerație (opțional)** scrie **Oprită. Dacă vrei, ajuți anonim la harta aglomerației.**, cu **Află mai multe**, care deschide aceeași fereastră. Cu numărarea pornită scrie **Telefonul tău e numărat anonim pe harta aglomerației.** |
| 11 | Pornești numărarea, închizi aplicația complet și o deschizi iar | **Numărare anonimă: pornită** rămâne. Alegerea se păstrează |
| 12 | **Mai multe** → **Diagnostic** → **Jurnal** | Linii „crowd sharing on” și „crowd sharing off”, cu ora fiecărei schimbări |

Testul trece dacă pașii 2, 3, 7 și 9 trec. Cifrele de la pașii 7 și 9 nu au prag de trecere; notează-le.

Dacă `total` nu crește la pasul 7: verifică în **Diagnostic** că **Internet** e **da**, că **Locație** scrie **întotdeauna** sau **cât timp folosești aplicația**, și că ești afară. Telefonul raportează doar cu o poziție cu precizie mai bună de 100 m. Notează ce vezi și trimite-mi raportul.

### Testul 18 · Modul organizator

**Telefoane:** 1 pentru pașii 1–10; un al doilea pentru pasul 12. Telefonul are server și cheie de organizator (Testul 16). Ai `<COD_ORGANIZATOR>`.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | **Mai multe** → **Organizator** | Ecranul **Mod organizator**, cu textul „Pentru echipa festivalului: vezi cât de aglomerat e, administrezi locurile și trimiți anunțuri pe toate telefoanele.”, câmpul **Codul de organizator** și butonul **Deblochează** (stins cât câmpul e gol) |
| 2 | Scrii un cod greșit și apeși **Deblochează** | Câmpul se golește. Apare, în roșu, **Codul nu este corect. Verifică-l și încearcă din nou.** În **Diagnostic** → **Jurnal**: „organizer code refused” |
| 3 | Scrii `<COD_ORGANIZATOR>` și apeși **Deblochează** | Se deschide ecranul cu trei file: **Panou**, **Locuri**, **Anunțuri**. În **Jurnal**: „organizer mode unlocked” |
| 4 | Fila **Panou** | Textul **Vezi numere, nu persoane.** Apoi „Actualizat chiar acum” (sau „Se încarcă cifrele…” câteva secunde), trei numere: **telefoane active**, **grupuri active**, **zone ocupate**; graficul **Telefoane active, ultima oră**; cardurile **Cele mai aglomerate locuri** și **Cele mai aglomerate zone**; rândul **Anunțuri în vigoare**; butonul **Blochează modul organizator** |
| 5 | Apeși **Închide** (sus, stânga). Închizi aplicația complet (aici ai voie) și o deschizi iar. **Mai multe** → **Organizator** | Se deschid direct cele trei file, fără cod. Modul organizator rămâne deblocat după relansare |
| 6 | Fila **Panou** → **Blochează modul organizator** | Fereastra **Blochezi modul organizator?**, cu „Ca să revii, vei avea nevoie din nou de cod.”, butoanele **Blochează modul organizator** și **Anulează**. Confirmi: revii la ecranul cu **Codul de organizator**. În **Jurnal**: „organizer mode locked” |
| 7 | Închizi aplicația complet, o deschizi, **Mai multe** → **Organizator** | Cere din nou codul. Blocarea rămâne după relansare |
| 8 | Deblochezi iar. Fila **Locuri** | Fără niciun loc: **Niciun loc încă. Adaugă scena, barurile, toaletele, punctul medical: oamenii văd cât de aglomerat e fiecare.** (sau **Încă nu am primit locurile de la server.**, câteva secunde), plus **Adaugă loc** |
| 9 | **Adaugă loc**. Lași numele gol și apeși **Salvează** | **Scrie un nume pentru loc.** |
| 10 | Scrii numele „Scena de test”, la **Tip** alegi **Scenă**, muți cursorul de la **Rază** pe 100 m, apeși **Pune locul unde sunt eu**, apoi **Salvează** | Fereastra se închide. În listă apare „Scena de test”, cu „liber · 0 telefoane” (puncte colorate după nivel) |
| 11 | Apeși pe „Scena de test” | **Modifică locul**. Schimbi numele în „Scena de test 2” și apeși **Salvează**. În listă numele s-a schimbat |
| 12 | Pe un al doilea telefon (cu server, în grup, pe harta), apeși **Locuri** în panoul de jos | Circa un minut mai târziu (telefonul cere locurile la 60 de secunde) apare „Scena de test 2”, cu „liber” și distanța. Pe harta apare un pătrat cu simbolul scenei. Notează în cât timp. Dacă nu apare, închide și redeschide aplicația pe al doilea telefon și notează |
| 13 | Pe primul telefon, trage rândul „Scena de test 2” spre stânga și apasă **Șterge** | Fereastra **Ștergi «Scena de test 2»?**, cu „Locul dispare de pe hărțile tuturor.”, **Șterge locul** și **Anulează**. Confirmi: rândul dispare |
| 14 | Pe al doilea telefon | Locul dispare din **Locuri** după circa un minut. Dacă era selectat, fișa lui dispare. Dacă ești în **Busolă** spre el, apare **Locul nu mai e pe listă. Organizatorul l-a scos sau l-a mutat.** cu **Înapoi la hartă** |
| 15 | Pe primul telefon: mod avion, apoi **Adaugă loc**, un nume, **Salvează** | Fereastra rămâne deschisă și spune **Serverul nu răspunde, așa că nu s-a salvat nimic. Încearcă din nou când ai semnal.** (de observat: textul exact poate diferi dacă iOS refuză conexiunea în alt fel) |
| 16 | Oprești modul avion. Pe fila **Panou** tragi în jos ca să reîmprospătezi | „Actualizat chiar acum” |

Testul trece dacă pașii 2, 3, 5, 7, 10, 11, 12 și 13 trec. Pașii 12 și 14 nu au prag de timp: notează-l.

La pasul 4, numerele depind de cine raportează: cu numărarea oprită pe toate telefoanele, **telefoane active** poate fi 0 și apare **Niciun telefon nu raportează acum. Numărăm doar telefoanele care au acceptat să trimită aglomerația.** Asta nu e o greșeală.

### Testul 19 · Stratul de aglomerație și locurile, ca utilizator obișnuit

**Telefoane:** 1, plus două noduri pe Mac. Telefonul are server. Ai un loc creat la Testul 18, pasul 10 (rază 100 m, poziția la tine). Dacă l-ai șters la pasul 13, creează altul la fel.

Pe Mac, în două ferestre de terminal, cu coordonatele telefonului. Nodurile nu au Bluetooth, deci nu se văd cu telefonul decât prin server:

```sh
cd Tools/ffnode
swift run ffnode run --name Martor1 --create --no-bluetooth --crowd-share \
  --backend https://findme-nibiru.duckdns.org --backend-key "$FF_KEY" \
  --lat <LAT> --lon <LON> --duration 1200
swift run ffnode run --name Martor2 --create --no-bluetooth --crowd-share \
  --backend https://findme-nibiru.duckdns.org --backend-key "$FF_KEY" \
  --lat <LAT> --lon <LON> --duration 1200
```

Acordul tău (**Numărare anonimă**) rămâne oprit: așa numărul de pe server e doar al nodurilor.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pornești doar **Martor1**. Pe telefon, harta, cu **Mai multe** → **Aglomerație** pornit. Aștepți 2 minute | Nimic desenat: un singur telefon într-o celulă nu se arată niciodată. Telefonul însuși cere regula „cel puțin 2 telefoane într-o celulă”. Pe Mac, linia `crowd` are `total` 1; celula, dacă e listată, are `level` `quiet` |
| 2 | Pornești și **Martor2**. Aștepți 2 minute | Pe hartă, în jurul poziției nodurilor, apare un pătrat colorat (celula de 50 m), mov pentru **foarte aglomerat**. Jos apare mica legendă cu **moderat**, **aglomerat**, **foarte aglomerat**. Pe Mac, linia `crowd` arată `total` 2 și în `top` o celulă cu `count` 2 și `level` `packed` |
| 3 | Treci pe **Radar** (comutatorul de sus, **Hartă** sau **Radar**) | Aceeași celulă se vede și pe radar |
| 4 | **Mai multe** → **Aglomerație** oprit | Pătratul și legenda dispar. Pornit, revin. Alegerea se păstrează după relansare |
| 5 | Oprești **Martor2** (Ctrl-C). Aștepți 4 minute | Pătratul dispare: un singur telefon nu se desenează, iar raportul lui Martor2 expiră după 3 minute |
| 6 | Pornești la loc ambele noduri, așteptând 2 minute. În panoul de jos apeși **Locuri** | Rândul „Scena de test” (sau cum ți-ai numit locul) cu **foarte aglomerat** și distanța. Dacă locul e departe de noduri, rămâne **liber** |
| 7 | Apeși pe rândul locului | Fișa înlocuiește panoul: numele, „Scenă · foarte aglomerat”, „2 telefoane din 2 · 20 m” (cifrele tale), o săgeată mică spre loc și butonul **Busolă** |
| 8 | Apeși **Busolă** | Ecranul cu „Scenă · foarte aglomerat” și o săgeată. Dacă ești în raza locului: **Ești chiar aici.** |
| 9 | Apeși **Închide** (X) pe fișă | Panoul revine |
| 10 | Pe telefon: mod avion | Stratul și locurile rămân cum au fost, fără a fi reîmprospătate (de observat: cât timp rămân) |

Numele locului și cifrele depind de ce ai creat. Fără locuri, **Locuri** arată **Organizatorul nu a adăugat încă niciun loc.**

**Despre `FF_MIN_COUNT`.** Serverul găzduit îl are pe 1. Atunci o celulă cu un singur telefon ajunge la telefon, dar aplicația o socotește „liberă” și n-o desenează. La un server cu valoarea implicită 3, o celulă cu 2 telefoane n-ar ajunge deloc la telefon, deci n-ai vedea nimic la pasul 2, iar locul ar apărea **liber**. Pe serverul găzduit nu poți încerca asta fără să-i schimbi setarea, deci nu o încerca; notează doar valoarea pe care o are serverul în ziua testului.

Testul trece dacă pașii 1, 2, 4 și 7 trec.

### Testul 20 · Anunț cu internet

**Telefoane:** 2 (O: organizator, R: primește), sau 1 plus Mac-ul. Amândouă cu server și cheie de organizator, amândouă în câte un grup, cu notificările permise. Internet pe amândouă. Ca să nu ajungă anunțul prin Bluetooth, R și O stau departe unul de altul sau au Bluetooth-ul oprit din **Settings**. Pe R aplicația rămâne deschisă pe hartă.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe O, **Mai multe** → **Organizator** → deblochezi → fila **Anunțuri** | Câmpul „Ce trebuie să afle toată lumea?”, un contor de caractere rămase, **Tip**, **Valabil** (30 min, 1 h, 3 h, 12 h), secțiunea **Așa apare pe telefoane** și **Trimite tuturor** (stins cât textul e gol) |
| 2 | Scrii „Test: scena mare se mută la 22:00”. Tip **Informare**, valabil **30 min** | Contorul scade. Previzualizarea arată **De la organizator**, textul și „Valabil până la” ora |
| 3 | Apeși **Trimite tuturor**, apoi **Trimite tuturor** în fereastră | Fereastra: **Trimiți anunțul tuturor?** cu „Ajunge pe fiecare telefon cu aplicația și nu poate fi retras. Rămâne vizibil până la” ora. După confirmare: **Trimis. Ajunge din telefon în telefon; poate dura câteva minute până la toți.** Textul se golește. Jos, **În vigoare acum** arată anunțul cu „expiră în 29 min, la” ora. Pe O nu apare banner și nu vine notificare: telefonul care trimite nu primește propriul anunț ca eveniment |
| 4 | Pe R, urmărești ecranul | Sus, sub bara de navigare, apare un banner cu **Anunț de la organizator** și textul. R vibrează scurt. Poate apărea și bannerul iOS, cu sunet, cu același text. Notează în cât timp după pasul 3. Bannerul din aplicație dispare singur după circa 20 de secunde |
| 5 | Pe R, **Mai multe** (are o bulină roșie) | Rândul **Anunțuri (1 nou)** |
| 6 | Apeși **Anunțuri (1 nou)** | Lista **Anunțuri**, cu „Informație”, textul și „acum 12 s · valabil până la” ora. Închizi cu **Gata**. Rândul din meniu scrie iar **Anunțuri**, fără bulină |
| 7 | Pe R, apeși pe banner (dacă mai e) | Se deschide aceeași listă |
| 8 | Pe O trimiți un al doilea anunț, tip **Urgent** | Pe R bannerul e roșu, cu **Anunț urgent de la organizator**, și **nu** dispare singur. Se închide cu X (**Închide**), cu glisare în sus sau apăsând pe el (care deschide lista) |
| 9 | Pe R, în Notification Center | Câte o singură notificare pentru fiecare anunț, cu titlul **Anunț de la organizator** (sau **Anunț urgent de la organizator**) și textul anunțului. Nu două |

#### Expirarea (cu Mac-ul)

Un anunț din aplicație ține cel puțin 30 de minute. Ca să nu aștepți, trimiți unul cu valabilitate de 2 minute de pe Mac. Telefonul R rămâne cu aplicația deschisă.

```sh
cd Tools/ffnode
swift run ffnode run --name Org --create --no-bluetooth \
  --backend https://findme-nibiru.duckdns.org --backend-key "$FF_KEY" \
  --organizer-code "$FF_COD" \
  --announce "Test expirare" --announce-after 20 --announce-valid 2 --duration 400
```

Fără `--organizer-pubkey`, nodul se configurează cu cheia derivată din cod; dacă `$FF_COD` nu e codul real, serverul refuză anunțul. Linia `"event":"announcementSent"` arată `id` și `validMinutes` 2.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 10 | Pe R, aștepți anunțul | Banner „Test expirare”. Nodul îl trimite la 20 de secunde după pornire, iar telefonul cere anunțurile la 30 de secunde. Notează în cât timp după pornirea nodului |
| 11 | Aștepți încă 2 minute, cu aplicația deschisă | Anunțul dispare din lista **Anunțuri**, care spune **Niciun anunț acum. Când organizatorul trimite unul, îl vezi aici și primești o notificare.** Notificarea din Notification Center rămâne (de observat: aplicația nu o șterge) |
| 12 | Repetă cu `--announce-valid 2`. Pe R pune modul avion până după expirare, apoi oprește-l | După ce ai internet iar, nu apare nimic: un anunț expirat nu se mai arată |

Testul trece dacă pașii 4, 5, 6 și 11 trec. Timpii de la pașii 4 și 10 nu au prag.

### Testul 21 · Anunț fără internet deloc

**Telefoane:** 2 (O și R), sau 1 plus Mac-ul. Ambele telefoane în mod avion, apoi Bluetooth-ul pornit din **Settings**. Wi-Fi oprit. Aplicațiile deschise, ecranele aprinse, la 3–5 m.

Fără al doilea telefon, Mac-ul e O (fără `--backend`, doar Bluetooth; `--announce-after` îți dă timp):

```sh
cd Tools/ffnode
swift run ffnode run --name Org --create --organizer-code "$FF_COD" \
  --announce "Test fara internet" --announce-after 30 --duration 300
```

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe O și pe R, **Mai multe** → **Diagnostic** | **Internet: nu**. **Legături deschise: 1** (după câteva zeci de secunde) |
| 2 | Pe O trimiți un anunț ca la Testul 20, pașii 1–3 (cu Mac-ul: linia `"event":"announcementSent"`) | **Trimis. Ajunge din telefon în telefon; poate dura câteva minute până la toți.** Fără mesaj de eroare, deși nu există internet (de observat: nu ar trebui să apară) |
| 3 | Pe R | Banner, vibrație și notificare ca la Testul 20, pasul 4. Notează în cât timp |
| 4 | Pe R, **Diagnostic** → **Jurnal** | O linie „announcement received”. Pe O: „announcement sent:” cu numărul de părți |
| 5 | Anunț lung: pe O scrii circa 280 de litere fără diacritice și trimiți | Pe R apare întreg, cu același text. Textul lung se trimite în mai multe părți și se reasamblează |
| 6 | R se îndepărtează până nu mai are legătură cu O (**Legături deschise: 0**). O trimite un anunț nou | Pe R nu apare nimic |
| 7 | R se întoarce lângă O | Anunțul apare pe R după ce se face legătura, fără ca O să mai trimită ceva. Notează în cât timp după ce **Legături deschise** devine 1 |

Testul trece dacă pașii 3, 4, 5 și 7 trec. Timpii nu au prag; notează-i.

### Testul 22 · Anunț la două salturi (criteriul pasului 8)

**Telefoane:** 3 (O, M, F), sau 2 telefoane plus Mac-ul ca O. Toate în mod avion, cu Bluetooth-ul pornit din **Settings**. Fără internet pe niciunul, aplicațiile deschise, ecranele aprinse.

- **O:** organizatorul (telefon cu modul organizator deblocat, sau Mac-ul cu comanda de la Testul 21).
- **M:** mijlocul. Într-un grup propriu, **diferit** de al lui F (anunțul nu are grup, deci nu contează).
- **F:** capătul îndepărtat. Trebuie să-l arate.

Cum te asiguri că F nu-l aude pe O direct: pui O și F la distanță mai mare decât cea la care s-a pierdut legătura la Testul 5, cu pereți sau clădire între ei, și M la mijloc. Apoi faci controlul din tabel.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | M oprește Bluetooth-ul din **Settings**. Pe O și pe F, **Diagnostic** | **Legături deschise: 0** pe amândouă. Înseamnă că O și F nu se aud |
| 2 | O trimite un anunț, tip **Informare** | Pe O: **Trimis…** |
| 3 | Aștepți 3 minute. Te uiți la F | Nu apare nimic. Dacă apare, F aude direct pe O: depărtează-i și reia de la pasul 1 |
| 4 | M pornește Bluetooth-ul și stă la mijloc | Pe M, **Diagnostic**: **Legături deschise: 2** (după câteva zeci de secunde) |
| 5 | Aștepți, urmărind F | Pe F apare anunțul, cu banner și notificare. Notează în cât timp de la pasul 4. E același anunț trimis la pasul 2: O i-l dă lui M când se face legătura, iar M îl retransmite lui F |
| 6 | Pe F, **Diagnostic** | **Legături deschise: 1** (doar M). **Jurnal**: „announcement received” |
| 7 | Pe M, **Diagnostic** | M afișează și el anunțul. **Retransmise** ar trebui să fi crescut față de pasul 4 (de observat) |

Variante (de observat; notează rezultatul):

- M construit fără `FF_ORGANIZER_PUBKEY` (Testul 16, varianta „Fără cheie de organizator”): nu afișează anunțul, dar dacă îl retransmite, F tot îl primește.
- M fără niciun grup, dar cu aplicația pornită după ecranul de permisiuni: încearcă și notează dacă F îl primește.

Testul trece dacă pașii 3 și 5 trec. Cifra de la pasul 5 nu are prag.

### Testul 23 · Anunț fals

**Telefoane:** 1 (sau 2) plus Mac-ul. Telefonul are cheia publică reală și e într-un grup, cu aplicația deschisă.

Pe Mac, un nod care semnează cu un cod de probă, nu cu cel real. Fără `--backend`: serverul ar refuza oricum un anunț semnat cu alt cod. Aici contează Bluetooth-ul:

```sh
cd Tools/ffnode
swift run ffnode run --name Fals --create --organizer-code "cod-de-proba-nu-e-cel-real" \
  --announce "ANUNT FALS" --announce-after 30 --announce-kind 3 --duration 300
```

Fără `--organizer-pubkey`, nodul se configurează cu cheia codului de probă. Telefonul are altă cheie.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe telefon, **Diagnostic** | **Legături deschise: 1** după câteva zeci de secunde (Mac-ul) |
| 2 | Aștepți pasul de 30 de secunde al nodului | Pe Mac apare linia `"event":"announcementSent"` cu un `id` și `"kind":3`. Anunțul a plecat |
| 3 | Te uiți 2 minute la telefon | Nu apare banner, nu vine notificare, nu vibrează. **Mai multe** nu arată **(1 nou)**. **Anunțuri** → **Niciun anunț acum. …** În **Jurnal** nu apare „announcement received”. Telefonul nu are un rând sau un contor care să spună „am respins un anunț fals”: de observat este lipsa oricărui semn |
| 4 | Controlul: același telefon, același loc. Mac-ul trimite cu codul real: `swift run ffnode run --name Org --create --organizer-code "$FF_COD" --announce "Anunt adevarat" --announce-after 30 --duration 300` | Pe telefon apare anunțul adevărat, cu banner și notificare. Asta arată că telefonul asculta și că primul n-a fost ratat din alt motiv |
| 5 | Opțional, cu un al doilea telefon, M, la un salt de telefonul de mai sus și cu aceeași cheie reală: repeți pașii 2–3 | Nici M nu afișează nimic |

Cum e proiectat: orice telefon retransmite orice cadru de anunț bine format, ca să-l ducă mai departe fără să-l poată citi (`docs/WIRE_FORMAT.md`). Deci telefonul **poate retransmite** cadrul fals la nivel de mesh, dar nu-l arată și nu-l ține în lista lui de anunțuri, deci nici nu-l mai trimite periodic. Dacă ai nevoie ca și retransmiterea să fie oprită, spune-mi: azi nu e.

Testul trece dacă pasul 3 trece (nimic afișat) și pasul 4 trece (cel adevărat se afișează).

### Testul 24 · Anunț cu aplicația în fundal sau cu telefonul blocat

**Telefoane:** 2 (O și R), sau 1 plus Mac-ul ca O.

**Pe Bluetooth.** Ambele telefoane în mod avion, cu Bluetooth pornit, aplicațiile deschise, la 3–5 m, **Legături deschise: 1** pe R înainte să-l blochezi (două telefoane blocate se descoperă greu).

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | R: blochezi ecranul și îl pui în buzunar | — |
| 2 | O trimite un anunț | Pe ecranul blocat al lui R apare o notificare **Anunț de la organizator** cu textul anunțului, cu sunet. Notează în cât timp |
| 3 | R: deblochezi, fără să apeși pe notificare | Pe hartă nu apare banner (anunțul a venit cât aplicația nu era în față). **Mai multe** are bulina roșie și **Anunțuri (1 nou)**. În listă, anunțul, cu „acum … · valabil până la” |
| 4 | Repeți pasul 2 cu un anunț nou. R blocat. Apeși pe notificare | Aplicația se deschide direct pe lista **Anunțuri**. Rândul din meniu nu mai are bulină |
| 5 | R: aplicația în fundal (Home), nu blocat. O trimite | Aceeași notificare, cu sunet |

**Pe internet.** Cu internet, Bluetooth oprit pe R.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 6 | R: blochezi ecranul 2 minute. O trimite un anunț | Fără prag: cu aplicația suspendată, nimic nu se citește de pe internet, deci notificarea poate să nu vină. Notează dacă vine și în cât timp |
| 7 | R: deblochezi și deschizi aplicația | Anunțul apare (telefonul cere anunțurile la 30 de secunde; de observat cât durează). Banner și notificare, dacă nu au venit deja. O singură notificare, nu două |

Notificarea apare doar dacă notificările sunt permise (**Settings → Notifications → FindMe**). Fără ele, lista și bulina merg la fel.

Testul trece dacă pașii 2, 3 și 4 trec. Pașii 5–7 sunt informativi.

### Ce îmi trimiți după Testele 16–24

- Pentru fiecare test: a trecut sau nu, și la ce pas.
- Testul 16: ce arată meniul în cele trei variante, și prima linie `started` de la `ffnode` (fără chei).
- Testul 17: în cât timp a crescut și a scăzut `total` (pașii 7 și 9).
- Testul 18: în cât timp a apărut și a dispărut locul pe al doilea telefon.
- Testul 19: valoarea `FF_MIN_COUNT` a serverului în ziua testului și liniile `crowd` de pe Mac.
- Testele 20–24: timpii notați, textul exact al notificărilor, și dacă la Testul 22 variantele fără cheie și fără grup au dus anunțul.
- Dacă ceva a picat: rapoartele de diagnostic de pe toate telefoanele, cu numărul testului. Ele nu conțin chei, coduri sau texte de anunț.

### Testul Oferte · O ofertă fără internet, care dispare singură

**Telefoane:** 2 (O organizator, R participant), ambele în grup, în mod avion cu Bluetooth-ul pornit din **Settings**, Wi-Fi oprit, aplicațiile deschise, la 3–5 m. R are notificările permise. Locurile (**Bar Universitate** sau altul) trebuie să fi ajuns pe ambele cât timp era internet; fără ele oferta apare, dar fără numele locului și fără notificare. Pentru notificare, R trebuie să fie la cel mult 150 m de locul ales.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe O, **Profil** → **Mod organizator** → **Trimite un anunț** → **Ofertă**: alegi locul, scrii „2 la 1 la bere”, **Ține** 15 min, **Pentru grup** oprit, apoi **Trimite tuturor** și confirmi | Rândul „Mai poți trimite 3 oferte în ora aceasta”. Mesajul **Trimis.** Fără eroare, deși nu există internet. Dacă trimiți 4 oferte în aceeași oră, la a cincea butonul e oprit și compunerea spune la ce oră poate pleca următoarea |
| 2 | Pe R, fila **Anunțuri** | Sus, secțiunea **Oferte** cu un card: numele locului, textul, **Expiră în 14:xx** care scade în fiecare secundă și, dacă locul e pe hartă, **Arată pe hartă** (apăsarea mută harta pe loc). Oferta nu apare și în lista de anunțuri de dedesubt. Cu R lângă loc, a venit o notificare **Ofertă lângă tine**; cu R departe, nu. Cu **Pentru grup** pornit pe O, pe R cardul spune „pentru grupul tău (N)” sau „adu-ți prietenii: mai trebuie N”, după mărimea grupului lui R. Lasă R pe ecran: la **0:00** cardul dispare singur, odată cu secțiunea dacă era singura (la 15 minute de la ora trimiterii, nu de la sosire), iar notificarea e retrasă |

Testul trece dacă pașii 1 și 2 trec. Notează în cât timp a apărut oferta pe R, ora la care a dispărut și dacă a venit notificarea. După a treia notificare de ofertă dintr-o oră pe R, următoarele nu mai vin (stau doar în secțiune).

## Ce urmează în acest document

Raportarea aglomerației prin Bluetooth, de la telefoane fără semnal, nu există încă (vezi `docs/LATER.md`), deci nu are teste. Ce se adaugă în aplicație după acest moment primește teste noi în acest document.

## Regia pe Mac

Regia (`Tools/regie`, vezi `Tools/regie/README.md`) e o fereastră pe Mac care trimite anunțuri semnate și schimbări de program prin Bluetooth. Testul arată că ele ajung din telefon în telefon, fără internet, și că un anunț fals nu apare.

**Dispozitive:** 3.

- **Mac-ul**, cu Regia: `cd Tools/regie && swift run regie`, pornită din Terminal. Codul de organizator se scrie în câmpul ferestrei (nu în terminal, nu într-un fișier). Cu `FF_ORGANIZER_PUBKEY` setată, un cod greșit e refuzat chiar acolo.
- **Telefonul A**, lângă Mac: mod avion, Bluetooth pornit, aplicația deschisă, într-un grup.
- **Telefonul B**, departe de Mac (în altă cameră, unde nu-l aude), dar la 3–5 m de A: mod avion, Bluetooth pornit, aplicația deschisă, într-un grup. Ambele telefoane au cheia publică reală.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pornești Regia și scrii codul | Banda de sus: **Bluetooth: pornit**, **Organizator: deblocat**. După câteva zeci de secunde **Telefoane legate acum: 1** (A). B nu trebuie să fie legat de Mac |
| 2 | **Vreme rea, adăpostiți-vă**, apoi **Trimite** | În Regie, sub buton: **Trimis la …**; în **Trimise** apare rândul, **valabil până la …**. Pe A, apoi pe B: banner și vibrație, textul „Vine o furtună. …”, iar în **Mai multe** → **Anunțuri** anunțul. Notează în cât timp ajunge pe B |
| 3 | Pe A și pe B: **Mai multe** → **Program** | **Programul se actualizează singur, și fără internet.** Corina Val e la **21:15–22:30**, pe Scena Principală |
| 4 | În Regie, la **Program**: alegi **Corina Val**, bifezi **Ora nouă**, scrii `23:30`, **Pune în mesaj**, apoi **Trimite** | În compunere, rândul gri, blocat: `@p1;a03;2330;-`, iar dedesubt „Corina Val începe la 23:30, nu la 21:15. Scena Principală.” În **Trimise**, rândul are semnul **program**. În Regie, Corina Val trece la 23:30–00:45, cu **înainte la 21:15** |
| 5 | Pe A și pe B: pagina **Program** | Corina Val la **23:30–00:45**, cu **înainte la 21:15** și **Actualizat la …**. Bannerul și lista **Anunțuri** arată doar textul pentru om, niciodată rândul `@p1;…` |
| 6 | În Regie: **DJ Faleză** → **Anulat** → **Pune în mesaj** → **Trimite**; apoi **Orchestra Farului** → **Ora nouă** `21:00` și **Altă scenă: Scena Plajă** → **Pune în mesaj** → **Trimite** | Pe A și pe B, în **Program**: DJ Faleză **Anulat**; Orchestra Farului pe Scena Plajă la 21:00–22:15, cu **mutat de pe Scena Principală** |
| 7 | În Regie: **Control-Option-Command-F** (sau punctul gri mic din colțul din dreapta jos) → **Pregătește trimiterea falsă**, apoi, în aceeași fereastră, **Confirm: trimite anunțul FALS** (primul clic doar pregătește butonul; al doilea trimite; dacă scrii ceva între ele, butonul se dezarmează și trebuie să pornești din nou) | În **Trimise** apare un rând **Urgent** cu semnul **fals (trebuie respins)**. Pe A și pe B, 2 minute: **nu apare nimic** — niciun banner, nicio vibrație, nimic nou în **Anunțuri**, **Program** neschimbat |
| 8 | Imediat după, un anunț adevărat: **Informare generală** → **Trimite** | Pe A și pe B apare „Apa potabilă e gratuită …”. Arată că telefoanele ascultau la pasul 7 și că anunțul fals nu a stricat trimiterea |
| 9 | Închizi fereastra Regiei | În Terminal, comanda se termină. `pgrep -fl regie` nu mai arată nimic |

Testul trece dacă pașii 2, 5, 6, 7 și 8 trec. Pe B, totul trebuie să ajungă doar prin A: dacă în Regie **Telefoane legate acum** ajunge la 2, B aude Mac-ul direct; mută-l mai departe.

Ce îmi trimiți: timpii de la pașii 2 și 5 (pe A și pe B), capturi ale paginii **Program** de pe B după pasul 6 și ale listei **Anunțuri** după pasul 8. Fără coduri sau chei.

## Busola: rotire calmă

Testul arată că tot ce se rotește cu telefonul (cadranul și săgeata din busolă, săgeata mică de pe carduri, conul de pe punctul „Tu”, harta cu „în sus = direcția telefonului”) merge pe drumul scurt, stă pe loc când telefonul stă, îngheață când busola nu e de încredere și nu sare la nord (decizia 107).

### Testul 25 · Rotire calmă

**Dispozitive:** 1 iPhone legat prin cablu la Mac, cu o aplicație de **depanare** (Debug) pornită din Xcode (nu din magazin), în aer liber sau lângă o fereastră (GPS), cu un prieten din grup care apare pe hartă. Un iPhone fără busolă nu poate face testul.

**Demonstrația (`-FFDemoData YES`).** Direcția din demonstrație e cea reală a telefonului (pe simulator, o direcție fixă): cu telefonul nemișcat nimic nu se rotește singur. Dacă vezi cadranul, săgeata sau conul învârtindu-se cu telefonul pe masă, testul a picat.

**Jurnalul.** În Xcode: **Product → Scheme → Edit Scheme… → Run → Arguments → Arguments Passed On Launch**, adaugi `-FFLogHeading` și, pe rândul următor, `YES`; rulezi aplicația (Run). Fiecare citire a busolei scrie în consola Xcode (sau în **Console.app**, telefonul ales în stânga, filtru: `category:heading`) o linie de forma:

`heading raw=212.4 accuracy=10.0 shown=212.4 continuous=212.4 state=good`

Doar numere: `raw` e direcția citită de iPhone (0–360), `accuracy` precizia busolei în grade (`-` dacă n-o dă), `shown` direcția filtrată (0–360), `continuous` unghiul după care se rotește ecranul (nu se întoarce la 0 la 360), `state` e `good`, `frozen` (citiri rele sau ecran în jos) sau `none`.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Deschizi busola spre un prieten (atingi prietenul pe hartă → **Busola**). Ții telefonul nemișcat 10 secunde | Săgeata și cadranul stau pe loc, nu tremură. În jurnal `raw` se schimbă cu 1–2° din când în când, `shown` rămâne **neschimbat** |
| 2 | Te întorci încet pe loc, o tură completă spre dreapta, apoi una spre stânga, trecând prin nord (N) | Cadranul se rotește lin, fără opriri și porniri (o întoarcere lentă, de câteva grade pe secundă, nu merge în salturi), fără să se răsucească înapoi când N trece prin sus. În jurnal, la trecerea prin nord, `raw` merge 359 → 0 → 1, `continuous` merge 359 → 360 → 361 (sau invers, 1 → 0 → −1), niciodată un salt de aproape 360 |
| 3 | Întoarce-te brusc cu 180° | Săgeata ajunge în cel mult o jumătate de secundă și nu face ocolul invers. În jurnal `continuous` crește (sau scade) cu aproape 180 în câteva linii |
| 4 | Mișcă telefonul în opt (cum cere iOS calibrarea), apoi ține-l lângă un magnet sau un difuzor mare, 6–8 secunde | Cât timp `accuracy` e negativ sau peste 30, `state=frozen`, iar săgeata **stă** pe ultima direcție bună (nu sare la nord). După 5 secunde de citiri rele busola spune „busola nu e disponibilă” (`state=none`); când `accuracy` revine sub 25 și iOS dă direcție, săgeata revine fără salt |
| 5 | Pune telefonul cu ecranul în jos pe masă 5 secunde, apoi ridică-l | În jurnal `state=frozen` cât e cu ecranul în jos; săgeata nu se mișcă; la ridicare revine la `good`, fără salt. Cu ecranul în sus, culcat, săgeata merge normal |
| 6 | Pe hartă apeși butonul „în sus = direcția telefonului” (săgeata cu linie) și te întorci repede de două ori (întâi spre stânga, apoi spre dreapta, trecând prin nord) | Harta se rotește după tine, dar cel mult cam un sfert de tură pe secundă (nu se zbate) și fără răsucire de 360° la nord. Conul de pe punctul „Tu” stă aproape drept în sus, fiindcă harta se aliniază cu telefonul. Apeși din nou butonul: harta se întoarce la nord |

Testul trece dacă pașii 1, 2, 4 și 6 trec. Ce îmi trimiți: 20–30 de linii de jurnal din jurul unui pas 2 prin nord și din pasul 4, și dacă vreo linie a avut `accuracy` mare cu `state=good`. Fără coordonate: jurnalul nu are.

## Numele punctului de întâlnire (card nou)

### Testul 26 · Punct de întâlnire cu nume

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe hartă apeși „+” (sau ții apăsat pe hartă) | Un card negru peste hartă: „Punct de întâlnire”, fraza „Mută harta sub steag și dă-i un nume.”, un câmp înalt cu steag, cinci sugestii pe un rând, butonul roz „Ne vedem aici” și „Renunță” alb. Fără verde, fără albastru, fără cuvântul „octeți” |
| 2 | Atingi câmpul | Chenarul câmpului devine roz; cardul urcă deasupra tastaturii, cele două butoane stau pe un rând, steagul de pe hartă se vede și nimic nu sare |
| 3 | Atingi „La bar”, apoi „La scenă” | Numele din câmp se înlocuiește de fiecare dată; apare butonul de ștergere (x) |
| 4 | Scrii un nume lung cu diacritice („Întâlnirea șăptămânii de după scenă”) | Câmpul se oprește singur și fraza de sub titlu devine „Numele e destul de lung.”; cardul nu își schimbă înălțimea; o vibrație ușoară la fiecare literă refuzată |
| 5 | Atingi (x) | Câmpul se golește; fraza de ajutor revine |
| 6 | Atingi harta | Tastatura se închide; cardul rămâne; harta se mișcă și ea |
| 7 | Atingi „Gata” pe tastatură | Tastatura se închide |
| 8 | Setări → Accesibilitate → Mărime text → cea mai mare (cu „Mărimi mai mari pentru accesibilitate”), deschizi cardul din nou | Titlul și butoanele nu sunt tăiate; butoanele stau unul sub altul |
| 9 | Pornești VoiceOver și treci prin card | Câmpul se citește „Numele punctului de întâlnire, opțional”, butonul de ștergere „Șterge textul”, fiecare sugestie „Sugestie: La bar” |
| 10 | Apeși „Ne vedem aici” | Cardul dispare; steagul stă pe hartă cu numele ales |
| 11 | Ecranul cu numele, profilul și codul de organizator | Același stil de câmp (negru, chenar gri, chenar roz la editare); nimic tăiat |
| 12 | Aplicația în tema Beach, Please! (și telefonul în aspect deschis), cardul deschis din nou | Cardul rămâne negru cu text alb, câmpul și sugestiile se citesc; butonul și chenarul iau culoarea temei |
| 13 | Cu tastatura deschisă, privești harta | Steagul verde se vede întreg sub bara de sus; la mărimea de text cea mai mare poate lipsi (nu e o greșeală de pașii 2–7) |
| 14 | Tastatura în română | Tasta de jos dreapta scrie „Gata” (în simulator era bifa albastră a tastaturii în engleză) |

Testul trece dacă pașii 2, 3, 4, 6 și 10 trec; pașii 3 și 6 (atingerea unei sugestii, atingerea hărții) nu au fost încercați încă pe niciun aparat. Fără coordonate în ce îmi trimiți: doar o captură de ecran pentru pașii 1, 2 și 4.

## Modul organizator: Regia pe telefon

Verifică ce nu se poate vedea din randările pe Mac: atingerile, derularea, redarea, tema și ecranele vechi. Un telefon, cu modul organizator pornit (Profil → Mod organizator) și Regia de pe Mac deschisă alături, pe setul „Nibiru, 3 zile”.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Profil → **Panou organizator** | Antet cu **NIBIRU**, eticheta **DATE DEMO**, cele trei zile, apoi bara cu **LIVE** ales (roz, cu linie dedesubt). Fundal negru, text alb, roz puțin |
| 2 | Compari **LIVE** cu Regia: aceeași zi, aceeași oră (cursorul la aceeași oră) | Același număr mare, aceleași numere în celule, aceleași „sub 10”, același vârf al curbei, aceeași ordine la „Pe locuri, acum” |
| 3 | Te uiți la hartă | Conturul sălii e o linie albă groasă, halele au discuri 1, 2, 3 și numele lor mari sub hartă, nicio cifră nu e acoperită de o linie |
| 4 | Apeși **redare**, apoi **x5**, apoi **pauză**; tragi cursorul | Ora și cifrele se mișcă; la capăt redarea se oprește; pauza oprește ceasul. Bara de jos rămâne deasupra marginii de jos a ecranului |
| 5 | Schimbi ziua (Sâmbătă, Duminică) | Cifrele se schimbă și se potrivesc cu Regia pe aceeași zi; ceasul revine lângă vârf |
| 6 | Derulezi bara de secțiuni lateral și apeși pe **LOCURI**, **GRUPURI**, **CAMPANII** | Aceleași numere și aceleași blocuri, în aceeași ordine ca în Regie. La **CAMPANII** fiecare campanie are numele pe linia ei și trei bare, fără nume suprapuse |
| 7 | La **LOCURI** alegi alt loc | Se schimbă „Ore de vârf” (și fluxurile evidențiate) |
| 8 | **ANUNȚURI** → **Compune un anunț**; la **CAMPANII** → **Trimite o campanie**; la **LOCURI** → **Editează locurile** | Se deschid compunerea reală și editorul real de locuri, cu **Închide** care te întoarce în Regie |
| 9 | **HARTĂ** | Cardul de intrare deschide harta pe tot ecranul, ca înainte (puncte și simularea rețelei); **închide** te întoarce în Regie |
| 10 | **UNELTE** → fiecare din cele trei rânduri | Se deschid anunțurile (tipare, oferte, schimbarea de program), editorul de locuri și panoul serverului (cu blocarea modului). Nimic din ce putea face organizatorul nu lipsește |
| 11 | Pe un iPhone SE sau cu text mărit cu o treaptă: repeți pașii 1 și 6 | Nimic tăiat, nimic suprapus, atingerile cad pe butoane de cel puțin 44 pt |

Testul trece dacă pașii 2, 3, 4, 8 și 10 trec. Ce îmi trimiți: capturi ale paginilor LIVE și CAMPANII, și ora la care ai comparat cu Regia. Fără coduri sau chei.


## Recap pe story Instagram (telefon cu Instagram instalat)

Netestat până acum cu aplicația Instagram reală. Telefonul are Instagram, autentificat.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pornești aplicația cu `-FFRecapNotify YES`, sau în Profil atingi „Trimite notificarea de recap” (doar build de debug). Aștepți câteva secunde | Vine notificarea „Recap-ul tău <festival> e gata”. Atingerea ei deschide recap-ul |
| 2 | Pe Acasă, sus, e cardul „Recap-ul tău e gata”; atingi „Vezi recap-ul” | Se deschid cele șapte cărți, cu poze, pe negru, alb și un accent |
| 3 | Pe orice carte atingi „Pune la story” | Se deschide Instagram în editorul de story, cu cartea ca fundal; sus numele festivalului, jos hashtagul tipărit pe imagine |
| 4 | Publici sau închizi story-ul și te întorci în aplicație | Recap-ul e unde l-ai lăsat |
| 5 | Atingi „Alte aplicații” | Foaia de distribuire a sistemului, cu imaginea și legenda cu hashtag (Mesaje, salvare imagine, Instagram) |
| 6 | Fără Instagram (sau cu schema blocată): atingi „Pune la story” | Se deschide pe loc foaia de distribuire de la pasul 5; butonul nu rămâne fără efect |

Hashtagul nu se pune automat în story: Instagram nu primește legendă. Doar ce e tipărit pe imagine apare.
## Coada virtuală (simulare)

Un telefon, aplicația cu datele demonstrative pornite. Verifică ce nu se vede din randările pe Mac: atingerile, notificarea și ceasul.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe hartă alegi un bar (de ex. Bar Universitate) | Sub cardul locului: „Așteptare: cam N min”, o bară, **DEMO** și butonul roz „Ține-mi locul la coadă” |
| 2 | Alegi o scenă | Fără linie de coadă; dacă ai bilet, pastila „Coadă la <loc> · locul N” rămâne |
| 3 | Apeși „Ține-mi locul la coadă” (acceptă notificările) | Bilet: „Ești al N-lea”, „Cam N minute”; poziția scade cam o dată la 2 secunde, bara avansează |
| 4 | Alegi alt loc cu coadă cât biletul e activ | Pastila „Coadă la <loc> · locul N” |
| 5 | Ieși din aplicație și aștepți | Notificarea „E rândul tău la <loc>” când poziția ajunge la 1 |
| 6 | Deschizi locul | „E rândul tău” în alb și butonul „Arată drumul” în roz (deschide busola spre loc, verifică că se deschide și pentru un loc fără prieten) |
| 7 | „Ieși din coadă” | Biletul dispare; revine linia cu așteptarea; nicio notificare nouă |

Testul trece dacă pașii 3, 5 și 6 trec. Nimic de aici nu a rulat încă pe un telefon. Lansare directă pentru capturi: `-FFDemoData YES -FFDemoQueue bar`.
## Regia: alerte pe reguli (ACUM)

### Testul 27 · Ce am de făcut acum

Lansezi cu `-FFDemoData YES -FFOrgUnlocked YES -FFOrgShow YES -FFOrgAlertsAt 1350` (sau intri în modul organizator și muți ceasul de redare pe 22:30, ziua a doua). Tot ce e aici e simulare.

| Pas | Faci | Vezi |
| 1 | LIVE, sub numărul mare | Cardul **ACUM** cu eticheta **DEMO** și două alerte: „Aura Lounge e la 100% din maximul lui: trimite lumea la Glow LED 360 (55%)” și „Food court e la 26% din maximul lui: trimite o ofertă celor din apropiere”. Punct roșu la prima, gri la a doua |
| 1 | LIVE, sub numărul mare | Cardul **ACUM** cu eticheta **DEMO** și două alerte: „Bar Aura e la 90%: trimite lumea la Bar Nexus (78%)” și „Food court e la 26%: trimite o ofertă celor din apropiere”. Punct portocaliu la prima, gri la a doua |
| 2 | Apeși **Trimite anunț** | Se deschide ecranul de anunțuri cu textul de redirecționare deja scris; nu a plecat nimic. **Închide** te întoarce în Regie |
| 3 | Apeși **Trimite ofertă** | Se deschide șablonul de ofertă cu locul și textul completate; nu a plecat nimic până nu apeși tu trimiterea |
| 4 | Pe bara de redare apeși play și lași ceasul să ruleze | Alertele se schimbă odată cu ora; la 18:00 cardul spune „Nimic de făcut acum”; în a doua zi, la 20:30, apare „Coadă mare la Intrare principală” fără buton |
| 5 | **UNELTE** → **Reguli** | Lista celor trei reguli cu pragurile, doar de citit; **Închide** te întoarce |
| 6 | Iei un iPhone SE sau text mărit cu o treaptă | Nimic tăiat, butoanele de cel puțin 44 pt |

Testul trece dacă pașii 1, 2, 3 și 5 trec. Ce îmi trimiți: o captură a cardului la 22:30 și una a listei de reguli.
## Comandă cu ridicare fără coadă (demo)

### Testul 27 · Comandă și ridicare

Totul e simulat pe telefon. Nu există prețuri sau plată.

| Pas | Ce faci | Ce trebuie să vezi |
|---|---|---|
| 1 | Pe hartă alege locul „Food court” (card de loc de mâncare) | Pe card apare butonul **Comandă** |
| 2 | Atinge **Comandă** | Foaia „Cartofiserie” cu „Exemplu de partener” și o singură dată eticheta **DEMO**; patru produse cu simbol și pas de cantitate; niciun preț |
| 3 | Înainte să alegi ceva | Butonul **Comandă și ridică fără coadă** e stins, cu „Alege cel puțin un produs.” |
| 4 | Alege 2 × „Meniu crispy” și 1 × „Limonadă”, apoi apasă butonul | Cardul de ridicare: cod de patru caractere mare, același cod ca QR, „Gata în cam 8 minute”, bară de progres, pașii „Primită”, „Se pregătește” |
| 5 | Așteaptă cam 24 de secunde (ceasul demo merge repede) | Minutele scad, bara se umple, „Gata de ridicat” apare cu accentul și butoanele **Arată drumul** și **Comandă nouă** |
| 6 | Ieși din aplicație imediat după pasul 4 și așteaptă | Vine notificarea „Comanda ta e gata la Cartofiserie” |
| 7 | Atinge **Arată drumul** | Foaia se închide și harta arată locul „Food court” selectat |
| 8 | În **Anunțuri**, la o ofertă de la un loc de mâncare | Sub ofertă apare **Comandă și ridică**, care deschide aceeași foaie |
| 9 | Atinge **Comandă nouă** | Te întoarce la meniu, cu un cod nou la următoarea comandă |

Testul trece dacă pașii 2, 4, 5 și 7 trec. Pentru captură cu lansare directă (build DEBUG): `-FFDemoData YES -FFDemoPickup YES`.
