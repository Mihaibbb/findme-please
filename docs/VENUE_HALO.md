# HALO Events Center: ce e real și ce e estimat

Pentru cine vorbește pe scenă despre harta locului. Fișierul: `FriendFinderDemo/Sources/Venue/Resources/halo-events.json`. Sursele și licențele: `docs/THIRD_PARTY.md`. Decizia: 102 din `docs/DECISIONS.md`.

## Real

- **Conturul clădirii** (9 puncte): OpenStreetMap, way 202691012.
- **Cele trei săli, cu nume, suprafață, înălțime și capacitate** (Nexus Hall 1.165 m² și 2.000 în picioare, Glow LED 360 474 m² și 800, Aura Lounge 440 m² și 650, toate cu 7,3 m înălțime): pagina operatorului Universum și halo.ro. Cifrele de capacitate sunt cele „cocktail”, adică în picioare.
- **Presă:** circa 2.400 m² în interior, 4.600 de persoane maximum în interior, ecran panoramic de 465 m², terasă exterioară de 2.000 m² anunțată pentru anul următor (deci nu există încă).
- **Parcările din jur** (Parcare D1 lipită de clădire, 250 de locuri; D2, 250; C, 500), **aleile de serviciu** din incinta Romexpo (46 de muchii, 40 de noduri) și **Bulevardul Expoziției**: OpenStreetMap. În OSM nu există nicio alee pietonală în incintă, doar căi de serviciu.
- **Barierele** de la Poarta C (nodul OSM 2126502975, unde era și „acces auto” dinainte) și de la poarta de nord (2126502965). Numele „Poarta C” este o legătură făcută de noi: Universum spune că accesul auto e prin „Intrarea C” din Bulevardul Expoziției, iar bariera e la acea intrare, dar OSM nu o numește așa.

## Estimat (se spune „estimat”, nu „măsurat”)

- **Ce sală stă unde în clădire** (`zones`, `estimated: true`): nu există plan public. Conturul e real, împărțirea e o presupunere.
- **Poarta Romexpo sud** (nodul OSM 10865788761, la circa 230 m de clădire): bariera există în OSM, dar numele „sud” și rolul de poartă a HALO sunt presupuse de noi, deci e marcată `estimat`.
- **Intrările HALO** (principala pe fațada de est, spre aleea de serviciu, și cea a sălii Nexus pe latura de vest): nicio sursă nu spune unde sunt. Universum spune doar „Intrarea C” pentru vehicule.
- **Toate cele 12 locuri**: scenele (în cele trei săli), Bar Glow (în Glow), Bar Terasă și food court (pe terenul liber din sud, unde ar veni terasa anunțată), toaletele, punctul medical (lângă intrarea principală) și cele trei intrări. Nu e confirmat nimic din asta.
- **Legăturile** dintre intrări, săli, locuri și aleile reale (16 `footpath`, 12 `indoor`, 3 `road-crossing`): sunt trasate plauzibil, nu măsurate. `road-crossing` se pune automat pe orice legătură estimată care taie o alee.
- **Numărul de oameni de pe fiecare loc**: simulat în demo (`demoCount`, cu o mișcare lentă). Nu există nicio numărătoare reală în demo. În aplicația reală numărul vine de pe server, din telefoane care au ales să fie numărate.

## De spus pe scenă

„Planul și aleile sunt din OpenStreetMap, sălile și capacitățile din prezentarea operatorului. Locurile din demo (baruri, food court, toalete) sunt amplasate de noi ca exemplu, iar organizatorul le mută unde sunt în realitate.” Nu se spune că știm intrările sau planul interior.

## Ce nu s-a găsit

Plan interior, poziția relativă a sălilor, fațada, intrarea pietonală, harta barurilor și a toaletelor. Un plan primit de la organizator se pune în `zones` (și în `places`, `paths`) fără cod nou; `python3 -I scripts/validate_venue.py` îl verifică.
