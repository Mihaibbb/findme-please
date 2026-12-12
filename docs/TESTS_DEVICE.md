# Teste pe telefoane

Pașii prin care se verifică fiecare criteriu de trecere pe iPhone-uri reale. Tot ce e aici e „de verificat pe telefon”: nimic din acest document nu e acoperit de testele automate.

## Înainte de orice test

### Ce trebuie pregătit

- Două iPhone-uri cu iOS 17 sau mai nou pentru Testele 1–7, 10, 11, 13 și 14. Trei pentru Testele 8, 9 și 12 (M2 și lanțul de salturi). Cinci pentru Testul 15 (M3).
- Internet pe telefoane (Wi-Fi sau date mobile) pentru Testele 7–11. Testele 8 și 9 cer un telefon fără semnal, pe care îl faci din modul avion.
- Un ceas sau un cronometru, și o hârtie sau o notiță pentru cifrele cerute.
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

- **Panoul de jos:** câte o pastilă pentru fiecare prieten, cu un punct colorat (verde, portocaliu sau roșu după vechime, gri fără poziție), numele și distanța. Mânerul de deasupra panoului îl deschide ca listă; un rând din listă arată „distanță · acum 4 s”.
- **Fișa prietenului:** apeși pe pastilă. Apar numele, „distanță · acum 4 s”, **Poziție în direct** (sau „de acum câteva minute”, sau „veche, prietenul s-ar putea să fi plecat”), **Sursă: Bluetooth**, **Sursă: internet** sau **Sursă: prin alt telefon**, plus butoanele **Vino la mine** și **Busolă**.
- **Ecranul Busolă:** săgeata, distanța și rândurile **Poziție**, **Actualizat**, **Sursă** și **Precizie**. Sursa e și aici.
- **Un prieten al cărui nume n-a sosit încă:** în panou și în listă scrie **Prieten**. Într-un ping scrie **Un prieten**.
- **Un prieten fără poziție încă:** în panou scrie „așteptăm poziția”.
- **Ecranul de diagnostic:** **Mai multe** → **Diagnostic**. Îl închizi cu **Gata**. Rândurile folosite în teste: **Internet**, **Legături deschise**, **Partajare**, **Etichetă grup**, **Primite**, **Retransmise**, **Ultimul cadru Bluetooth**, **Ultimul pachet internet**, **Ultima publicare internet**, **Ultima eroare internet**, și secțiunea **Jurnal**.

Vechimea: sub un minut e „în direct”, până la 10 minute „de acum câteva minute”, apoi „veche”.

## M2 · Internet și punte

**Criteriu:** un telefon în mod avion (cu Bluetooth pornit) e văzut, prin al doilea telefon care are semnal, de un al treilea telefon aflat departe sau cu Bluetooth oprit. Al treilea telefon trebuie să arate sursa **prin alt telefon**.

Pe internet, un telefon își trimite poziția la 20 de secunde sau când s-a mișcat cu peste 20 m. O vechime de până spre 20 de secunde pe internet e deci normală; pe Bluetooth e sub 10.

### Testul 7 · Doar internet

Telefoanele se numesc **A** (cel care se uită) și **B** (prietenul). Împerecheați-le întâi ca la M1, pașii 1–4 din „Pregătire”, cu telefoanele lângă voi. Amândouă au semnal și aplicația deschisă.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B pleacă într-un loc unde Bluetooth-ul nu ajunge la A: altă clădire sau mult dincolo de distanța notată la Testul 5, fără vedere directă | — |
| 2 | Pe A, deschizi **Mai multe** → **Diagnostic** | **Legături deschise: 0**. **Internet: da** (poate rămâne „nu” circa 20 de secunde după pornire, până la prima publicare) |
| 3 | Te uiți la panoul de jos al lui A | B apare. Notează în cât timp |
| 4 | Apeși pe B | **Sursă: internet**, distanță în metri și vechime |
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
| 2 | Repeți pașii 3–5 de mai sus | B apare la A cu **Sursă: internet** |

Pe un telefon real nu s-a încercat până acum internetul cu Bluetooth oprit. Dacă B nu apare deloc, notează asta și trimite-mi rapoartele de diagnostic.

### Testul 8 · Puntea

Trei telefoane, toate în același grup. Împerecheați-le ca la M1: unul creează grupul, celelalte două scanează, cu telefoanele lângă voi. Abia apoi le pregătiți așa:

- **A:** telefonul fără semnal. Mod avion pornit, apoi Bluetooth-ul pornit din **Settings**. Wi-Fi-ul rămâne oprit.
- **B:** puntea. Are semnal, Bluetooth pornit, **aplicația deschisă și ecranul aprins**. Stă lângă A, la 1–2 m. Planul cere asta: o punte blocată nu e garantată, fiindcă două iPhone-uri blocate se descoperă greu.
- **C:** cel care se uită. Are semnal. **Bluetooth-ul oprit din Settings.** Dacă îl lași pornit, poziția ar putea ajunge direct prin Bluetooth și testul nu dovedește nimic. Stă în altă încăpere, sau mai departe.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe C, te uiți la ecran | Bannerul **Bluetooth-ul e oprit…**: e normal. B apare cu **Sursă: internet** |
| 2 | Pe B, deschizi **Mai multe** → **Diagnostic** | **Legături deschise: 1**. **Internet: da** |
| 3 | Pe C, aștepți să apară A | A apare în panou. Notează în cât timp |
| 4 | Pe C, apeși pe A | **Sursă: prin alt telefon** |
| 5 | Pe B, la diagnostic, te uiți la **Primite** și la **Ultima publicare internet** | **Primite** crește, iar **Ultima publicare internet** are o valoare recentă |
| 6 | Pe A, te uiți în panou | B apare cu **Sursă: Bluetooth**. C nu are poziție nouă (poate apărea cu „așteptăm poziția” sau cu o poziție veche). Puntea urcă doar spre internet: A nu primește nimic de pe internet. E limita acceptată, nu o greșeală |
| 7 | Controlul: A se îndepărtează de B, dincolo de raza notată la Testul 5 | Pe C, vechimea lui A crește și nu mai scade; după un minut scrie „de acum câteva minute”. Asta arată că B era cel care ducea poziția |
| 8 | A se întoarce lângă B | Pe C, vechimea lui A scade din nou, tot cu **Sursă: prin alt telefon** |

Pe C, vechimea lui A poate fi mai mare decât pe Bluetooth: puntea urcă cel mult o poziție la 10 secunde pentru același telefon. Măsurat cu un Mac fără internet și un iPhone punte: poziția a fost văzută în 5 s.

Testul trece dacă la pașii 3 și 4 apare A cu **prin alt telefon** și dacă pasul 7 arată că vechimea lui A crește când B nu-l mai aude. Timpul de la pasul 3 nu are prag; notează-l.

Dacă la pasul 4 scrie **Sursă: Bluetooth**, Bluetooth-ul lui C nu era cu adevărat oprit. Dacă scrie **Sursă: internet**, A nu era în mod avion.

### Testul 9 · Puntea din alt grup

Aceeași aranjare ca la Testul 8, cu o schimbare: **B nu e în grupul lui A și C.** Puntea trebuie să ducă pachetele chiar dacă telefonul nu le poate citi.

Pregătire: A creează un grup și C îl scanează (cu Bluetooth-ul lui C pornit, lângă A). Apoi C își oprește Bluetooth-ul. B nu scanează nimic: își face propriul grup, singur.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Dacă B era în grupul lui A: pe B, **Mai multe** → **Părăsește grupul** → **Părăsește grupul** în fereastra de confirmare. Apoi **Creează un grup** și **Gata** | B e într-un grup nou, singur. În panou: **Așteptăm poziția prietenilor. Ține aplicația deschisă câteva secunde. Dacă cineva nu a intrat încă în grup, arată-i codul.** |
| 2 | A: mod avion, apoi Bluetooth pornit. A stă lângă B. B are semnal, aplicația deschisă, ecranul aprins | — |
| 3 | Pe C, aștepți să apară A | A apare cu **Sursă: prin alt telefon**. Notează în cât timp |
| 4 | Pe B, te uiți în panou și pe hartă | B nu-i vede pe A și pe C: panoul rămâne cu mesajul de la pasul 1, iar pe hartă nu e nimeni în afară de **Tu** |
| 5 | Pe B și pe A, deschizi **Diagnostic** și compari **Etichetă grup** | Sunt diferite |
| 6 | Pe B, la **Diagnostic**, urmărești **Primite**, **Ultimul cadru Bluetooth** și **Ultima publicare internet**, cât A e lângă el | **Primite** crește, **Ultimul cadru Bluetooth** e recent și **Ultima publicare internet** e recentă: B aude cadrele lui A și le urcă, deși nu le poate citi |

Testul trece dacă pașii 3 și 4 trec. Măsurat cu un iPhone într-un alt grup: poziția unui nod a fost văzută de un al treilea în 5 s, iar telefonul nu a putut citi pachetele.

### Ce îmi trimiți după M2

- Pentru Testele 7, 8 și 9: a trecut sau nu, și la ce pas.
- Timpii din Testul 7 (pașii 3, 7 și 8), din Testul 8 (pasul 3) și din Testul 9 (pasul 3).
- Dacă numele prietenului a apărut târziu pe internet: cât a întârziat.
- Dacă ceva a picat: rapoartele de diagnostic de pe toate telefoanele implicate, cu numărul testului.

## M3 · „Vino la mine” și pauza

Planul nu fixează praguri pentru aceste două funcții. Testele spun ce trebuie să se vadă; timpii îi notezi.

### Testul 10 · „Vino la mine”

**A** trimite, **B** primește. Același grup, aplicațiile deschise. La B, notificările trebuie să fie permise: **Settings → Notifications → FindMe**. În aplicație le vezi la **Mai multe** → **Permisiuni**, rândul **Notificări**: **Notificările sunt permise.**

#### Pe Bluetooth

Ambele telefoane în mod avion, cu Bluetooth-ul pornit din **Settings**, la 5 m unul de altul. Nu există altă cale decât Bluetooth.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe A, apeși pe B în panou, apoi **Vino la mine**. Prima dată | Sub butoane apare, de exemplu, „Ana primește mesajul «Mihai te caută».” Butonul devine **Trimis** și rămâne stins circa 10 secunde |
| 2 | Pe B, cu aplicația deschisă pe hartă | B vibrează scurt. Sus apare un banner cu **A te caută** (cu numele lui A) și butonul **Arată-mi unde e**. Poate apărea și bannerul iOS al notificării, cu sunet: e normal. Notează în cât timp a sosit |
| 3 | Pe B, aștepți fără să atingi | Bannerul dispare singur după circa 20 de secunde |
| 4 | Pe A, după ce **Trimis** a dispărut, trimiți din nou. Pe B, apeși **Arată-mi unde e** | Se deschide ecranul **Busolă** al lui A |
| 5 | A trimite din nou. Pe B, apeși **X** de pe banner (**Închide**) | Bannerul se închide |
| 6 | B: aștepți cel puțin 20 de secunde de la ultimul ping, blochezi ecranul. A trimite | Pe ecranul blocat al lui B apare o notificare cu titlul **A te caută** și textul **Deschide FindMe ca să vezi încotro e.**, cu sunet. Notează în cât timp |
| 7 | Pe B, apeși pe notificare | Aplicația se deschide direct pe **Busolă**, la A |
| 8 | B: blochezi din nou. A trimite, așteaptă 12 secunde și trimite încă o dată | O singură notificare: pentru același prieten se trimite cel mult una la 20 de secunde |
| 9 | Pe B, **Mai multe** → **Diagnostic** → **Jurnal** | Câte o linie „ping received” pentru fiecare ping trimis de A, nu câte trei. Un ping pleacă în trei copii, dar B afișează unul |

La pasul 8, dacă a doua notificare apare totuși, spune-mi cât a trecut între pinguri.

#### Pe internet

Fără mod avion. B își oprește Bluetooth-ul din **Settings**, sau stă departe de A, ca la Testul 7. Aplicația lui B rămâne **deschisă**.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | A trimite **Vino la mine** | La B: vibrație și bannerul **A te caută**. Notează în cât timp. Măsurat cu un iPhone și un Mac: 1–5 s |
| 2 | B: blochezi ecranul. A trimite | Fără prag. Cu aplicația suspendată nu se citește nimic de pe internet, deci notificarea poate să nu vină cât ecranul e blocat. Notează dacă vine |
| 3 | B: deblochezi și deschizi aplicația | Pingul poate apărea acum, cu întârziere. Notează dacă apare |
| 4 | Dacă apare un ping vechi, de acum câteva minute | E un cusur cunoscut al demo-ului: un ping vechi rămas pe server e livrat la repornire. Nu e un test picat |

#### Fără notificări

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | B: **Settings → Notifications → FindMe** → oprești notificările | — |
| 2 | Pe B, **Mai multe** → **Permisiuni** | Rândul **Notificări**: **Notificările sunt oprite. Vei vedea cine te caută doar cât ai aplicația deschisă.** |
| 3 | B: aplicația deschisă. A trimite | Bannerul din aplicație apare. Cu ecranul blocat nu apare nimic |

Testul 10 trece dacă pașii 1–7 de la Bluetooth și pasul 1 de la internet trec.

### Testul 11 · Pauza

**A** se uită, **B** pune pauză. Același grup, aplicațiile deschise, telefoanele lângă voi, pe Bluetooth.

| Pas | Ce faci | Ce trebuie să vezi |
| --- | --- | --- |
| 1 | Pe B, deschizi **Mai multe** | Secțiunea **Prietenii îți văd poziția**, cu **Pauză 15 minute**, **Pauză 1 oră** și **Pauză până apăs «Reia»** |
| 2 | Alegi **Pauză 15 minute** | Sus apare bannerul **Prietenii nu îți văd poziția acum**, cu „până la” și ora de sfârșit (peste 15 minute, ora locală), și butonul **Reia** |
| 3 | Pe B, deschizi **Mai multe** | Secțiunea s-a schimbat în **Prietenii nu îți văd poziția acum**, cu **Reia** |
| 4 | Pe B, **Mai multe** → **Diagnostic** | Rândul **Partajare: în pauză** |
| 5 | Pe A, te uiți în panou | B apare cu „a pus pauză”, fără distanță, cu punct gri. Notează în cât timp |
| 6 | Pe A, apeși pe B | Fișa spune **B a pus pauză. Nu îți arată unde e până reia.** (cu numele lui B). B dispare de pe hartă și de pe radar |
| 7 | Pe A, apeși **Busolă** | Același text, cu o pictogramă de pauză. Nicio săgeată, nicio distanță |
| 8 | Pe A, apeși **Vino la mine** | Pe B sosește pingul, ca la Testul 10. Un ping merge și în timpul pauzei |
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
| 6 | Pe A, apeși pe C | **Sursă: Bluetooth**. Poziția vine prin B, dar aplicația nu arată saltul și nu are etichetă pentru el |
| 7 | Pe B, la **Diagnostic**, te uiți la **Retransmise** | Crește cât timp A și C se văd |
| 8 | Pe C, te uiți la A | La fel: A apare cu **Sursă: Bluetooth** |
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
| 5 | Toți cinci ajung pe hartă | Cât a durat, de la prima ta frază până când toți cinci sunt în grup |

Dacă cineva e blocat și nu mai înaintează, ajută-l, dar scrie ora, persoana și exact ce i-ai spus. Asta e o intervenție.

#### Faza 2 · Găsirea

Răspândește-i. Din acest punct nu mai spui nimic.

| Pas | Ce observi | Ce notezi |
| --- | --- | --- |
| 1 | Ce fac cu telefonul: se uită pe hartă, pe panou, apasă pe un nume | Ce apasă primul. Cine ajunge la **Busolă**. Cine nu înțelege ce arată săgeata |
| 2 | Cine folosește **Vino la mine** | Cine, spre cine, și ce face cel care primește |
| 3 | Cine deschide **Mai multe**, alege o pauză sau **Părăsește grupul** | Cine și de ce |
| 4 | Un om ajunge lângă un prieten. Sub 10 m (sau sub precizia GPS-ului) pe fișă apare „sub 10 m”, iar pe **Busolă**: **… e aproape. Uită-te în jur.** | Cine vede acest text și dacă înțelege că trebuie să se uite în jur |
| 5 | Fiecare ajunge fizic la cel puțin un alt om | Pentru fiecare, cât a durat de la a doua frază până la întâlnire |
| 6 | Toți cinci ajung în același loc | Cât a durat până se adună toți cinci |

#### Ce îi întrebi la sfârșit

Pune întrebările pe rând, fără să sugerezi răspunsul. Notează răspunsurile cuvânt cu cuvânt.

1. „Ce ai crezut că face aplicația când ai deschis-o?”
2. „A fost ceva ce nu ai înțeles?”
3. „Ai văzut un buton sau un text pe care nu l-ai folosit? De ce?”
4. „Ai primit o notificare? Ai înțeles-o?”
5. „Ai fi folosit-o și fără mine?”

#### Cum se hotărăște dacă trece

Planul nu fixează un prag de timp. Testul trece dacă toți cinci au intrat în grup și s-au găsit în parc, fără alte explicații decât cele două fraze de mai sus. Dacă a trebuit să explici ceva, testul nu trece; ce a trebuit explicat e rezultatul cel mai util, deci scrie-l cu precizie.

Limite pe care să le știi dinainte, ca să nu le iei drept greșeli: prima poziție a unui prieten poate dura câteva secunde; pe internet vechimea poate urca spre 20 de secunde; numele unui prieten poate apărea cu **Prieten** până la un minut; la început harta poate porni pe **Radar**, deși există internet (limită cunoscută, nu o greșeală); două telefoane blocate se descoperă greu.

### Ce îmi trimiți după M3

- Pentru Testele 10 și 11: ce am cerut mai sus.
- Pentru Testul 15: notițele tale, pe faze, cu ora fiecărei intervenții și ce ai spus.
- Cât a durat intrarea în grup (faza 1, pasul 5), prima întâlnire și adunarea celor cinci.
- Răspunsurile la cele cinci întrebări de la sfârșit.
- Rapoartele de diagnostic de pe telefoanele celor care nu s-au găsit cu ceilalți, fiecare cu numele persoanei.
- Modelele și versiunile de iOS ale celor cinci telefoane.

## Ce urmează în acest document

Aglomerația, locurile, anunțurile organizatorului și modul de organizator nu au teste aici, pentru că ecranele lor se scriu acum. Vor primi o secțiune proprie în acest document după ce ajung în aplicație.
