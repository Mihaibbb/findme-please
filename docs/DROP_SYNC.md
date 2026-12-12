# Drop Sync

„Artistul sau DJ-ul apasă un buton și toate telefoanele din mulțime se aprind în aceeași culoare, în același moment, fără internet.” Acest document spune ce face funcția, ce valori implicite are, cât de precisă e, ce poate face un atacator din rază și cum o încerci cu două telefoane. Formatul cadrelor e în [WIRE_FORMAT.md](WIRE_FORMAT.md) secțiunea 14; deciziile sunt 70–78 în [DECISIONS.md](DECISIONS.md).

## Cum merge

- Un drop (cadrul `0x31`) poartă ora exactă a aprinderii (`fireAt`), nu „acum”. E semnat cu cheia organizatorului sau cu cheia unui DJ care are un permis (`0x32`) semnat de organizator. Un drop nesemnat sau semnat greșit nu aprinde nimic.
- Drop-ul călătorește pe mesh-ul Bluetooth existent: trimis imediat, apoi la 0,5 s și la 1,5 s, și oricărui vecin nou până la `fireAt`. Cheia de conținut a unui drop verificat e ținută până se termină drop-ul (decizia 72), deci copiile nu mai inundă rețeaua.
- Telefoanele își apropie ceasurile printr-un NTP simplificat cu vecinii (cadrul `0x33`, fără semnătură, ttl 0), **doar** cât un drop așteaptă sau în cele 10 minute de după ultima activitate de organizator (decizia 73).

## Valori implicite (decizia 75)

| Ce | Valoare |
| --- | --- |
| Cine participă | Orice telefon al cărui build are cheia publică a organizatorului (`FFOrganizerPublicKey`), dacă „Particip la Drop Sync” nu e oprit. Implicit pornit. |
| Cu aplicația în față | Ecranul se face în culoarea drop-ului, la luminozitate maximă, cât ține drop-ul (1–30 s), cu un mic „×” care îl închide pe acel telefon. Apoi luminozitatea și ecranul aprins revin. |
| Cu aplicația în fundal | Nimic. Fără numărătoare, fără notificare. |
| Lanterna | Doar cu „Și lanterna”. Implicit oprit. |
| Avertisment | O dată, înainte de primul drop: „Am înțeles” sau „Nu particip”. Până atunci niciun drop nu aprinde nimic. |
| Strobe | Niciodată. Lumina se schimbă cel mult o dată pe secundă (durata cel puțin 1 s, cel puțin 3 s între drop-uri, două efecte: culoare fixă și tranziție lentă). Motorul respinge orice altceva; testat. |
| Permis de DJ | 10 minute – 6 ore, implicit 2 ore (un set). Expirarea se vede la organizator (când face codul) și la DJ. Retragere: nu mai dai alt permis; nu există listă de revocare. |
| Avans „ACUM” | 4 s. |

Pagina de setări (Profil) pune `DropSyncSettingsRows()` sau `DropSyncSettingsSection()` (`FriendFinderDemo/Sources/DropSync/DropSyncSettingsRows.swift`) unde vrea; rândurile nu apar dacă build-ul n-are cheie de organizator.

## Precizie

- **Fără corecție de ceas:** telefoanele se aprind cu diferența dintre ceasurile lor, de obicei sub o zecime de secundă când ceasul e luat din rețea, dar posibil 1–2 s.
- **Cu corecție** (câteva runde, adică câteva zeci de secunde de vecinătate): zeci de milisecunde între telefoane la unul-două salturi, plus jitterul intervalului de conexiune Bluetooth (15–30 ms pe direcție, pe care formula simetrică nu-l vede). Drop-ul poartă o oră absolută, deci întârzierile de retransmisie nu contează cât drop-ul ajunge înainte de `fireAt`.
- **Primul drop al serii**, fără runde înainte, se corectează cu cele două runde cel mult care încap în avansul de 4 s. De aceea organizatorul face un drop de probă (de exemplu la verificarea sunetului): el deschide fereastra de 10 minute pe telefoanele din jur.
- **Pe telefon**, lanterna are o latență de pornire de zeci până la sute de milisecunde, în funcție de model; ecranul nu are.
- Nimic din aceste cifre nu e măsurat pe telefoane. Testele de pe calculator arată că formulele și limitele se comportă cum scrie; precizia reală se vede doar cu telefoane (mai jos).

## Ce poate face un atacator din rază

- **Nu poate aprinde telefoane.** Fiecare drop e semnat; cheia organizatorului nu pleacă de pe telefonul lui.
- **Nu poate repeta un drop vechi:** se refuză ce vine cu peste 1 s după `fireAt`, ce are același ID, ce e lângă alt drop (sub 3 s) și ce depășește 16 drop-uri ținute.
- **Poate folosi un permis de DJ prins** (fotografiat sau copiat) până expiră (cel mult 2 ore implicit). Nu poate fi retras. Poate porni drop-uri, nu mai des de o dată la 3 s, nu cu strobe, cel mult 4 ținute pe permis și cel mult 10 minute înainte (decizia 77). Nu poate bloca drop-urile organizatorului: acestea au prioritate și scot drop-urile cu permis dacă e plin sau prea aproape.
- **Poate muta momentul drop-ului pe un telefon cu cel mult 2 s** (decizia 78), dacă ține cel puțin tot atâtea dintre legăturile directe ale telefonului cât vecinii cinstiți (doi mincinoși contra unuia câștigă mediana; cadrele de ceas nu sunt semnate). Cel mult 0,5 s pe rundă și 2 s în total. Nu poate aprinde telefonul și nu poate opri un drop (avansul e de 4 s sau mai mult). E un efect asupra spectacolului, nu o limită de securitate. Un singur vecin care minte nu mută un telefon care are alții, și nu se aplică nicio corecție din mai puțin de doi vecini (decât dacă telefonul are unul singur).
- **Poate obosi bateria** trimițând cereri de ceas: răspunsurile sunt limitate la 30 pe secundă și nu pornesc nicio rundă proprie.
- **Poate bruia** radioul. Atunci nimic din rețea nu merge, nici drop-urile.

## Încearcă-l cu două telefoane

Ai nevoie de două telefoane cu același build (cu `FFOrganizerPublicKey` pus) și de codul de organizator. Telefonul **A** e organizatorul, **B** e mulțimea.

1. **A și B:** deschide aplicația, Bluetooth pornit, telefoanele unul lângă altul. La avertisment apasă „Am înțeles”.
2. **A:** meniul → Organizator → introdu codul → înapoi → meniul → **Drop – lumini sincronizate**. Înainte de orice drop, „Ceas sincronizat” spune „încă fără vecini”: fără drop sau permis, telefoanele nu fac runde de ceas.
3. **A:** alege o culoare, apasă **ACUM** o dată, ca probă: B se aprinde, iar de acum rundele de ceas rulează 10 minute. După câteva secunde, „Ceas sincronizat” de pe A și B arată „… ms · 1 telefon”. Așteaptă 30 s și apasă **ACUM** a doua oară: asta e măsurătoarea. **B** (aplicația în față) trebuie să se facă în culoarea aleasă, deodată cu A, la 4 s după apăsare, apoi să revină. Filmează cele două ecrane împreună la 240 fps ca să vezi diferența între ele (în cadre de 4 ms).
4. **B:** apasă „×” în timpul unui drop: se închide doar pe B.
5. **B:** în setări oprește „Particip la Drop Sync”; A apasă ACUM; B nu face nimic. Pornește-l la loc.
6. **B:** pornește „Și lanterna”; A apasă ACUM; lanterna lui B se aprinde. Ține B în buzunar, cu ecranul blocat sau aplicația în fundal: nu se aprinde nimic.
7. **DJ:** pe **A**, în ecranul Drop, „Dă acces unui DJ”, 2 ore, nume, **Creează codul de DJ**. Pe **B**, „Scanează codul de DJ”. Se vede „Ai acces de DJ … până la HH:MM:SS”. Acum **B** apasă ACUM și A se aprinde. (A e și el organizator; ca să vezi un drop doar cu permis, ieși din modul organizator pe A.)
8. **Atac:** dacă ai un al doilea organizator (alt cod) sau un build cu altă cheie, un drop de la el nu trebuie să aprindă nimic.

Ce trimiți înapoi: pentru pasul 3 diferența dintre ecrane (în cadre) și valoarea „Ceas sincronizat”; pentru 6 cât după ecran se aprinde lanterna; pentru 7 dacă merge fără internet și cu Wi-Fi oprit.

## Ce nu s-a verificat

- Nimic pe telefoane: nici precizia, nici că luminozitatea revine, nici lanterna, nici fereastra de 10 minute.
- Că trei sau mai multe telefoane converg la fel de bine ca două (testul de calculator are două și trei noduri simulate).
- Că „×” rămâne atins ușor peste o culoare deschisă.
