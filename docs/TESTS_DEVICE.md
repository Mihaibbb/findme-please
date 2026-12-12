# Teste pe telefoane

Pașii prin care se verifică fiecare criteriu de trecere pe iPhone-uri reale. Tot ce e aici e „de verificat pe telefon”: nimic din acest document nu e acoperit de testele automate.

## Înainte de orice test

### Ce trebuie pregătit

- Două iPhone-uri cu iOS 17 sau mai nou (trei pentru M2, cinci pentru M3).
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

Deschide ecranul de diagnostic (pictograma cu stetoscop), apasă **Copiază** pe **ambele** telefoane și trimite-mi cele două texte, împreună cu numărul testului și pasul la care s-a oprit. Raportul nu conține poziții.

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
| 2 | Pe A, apeși pe B | Ecranul cu săgeată, distanța în metri și vechimea („acum 2 s”) |
| 3 | Aștepți 30 de secunde | Vechimea nu trece de 10 secunde |
| 4 | Deschizi diagnosticul pe A | Cel puțin o legătură, cu „limită de scriere” de 100 sau mai mult |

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
