# Decizii tehnice

Acest document fixează regulile cerute de tichete (unități, filtrare,
calcule, sincronizare) și limitele cunoscute.

## 1. Utilizatori, roluri și autentificare

- Aplicația este multi-user, cu înregistrare liberă din aplicație.
- Rolurile sunt `user` și `admin`, stocate în `users.role` și validate
  printr-o constrângere în baza de date.
- **Primul cont real** (cu parolă) creat devine automat `admin`.
  Utilizatorii vechi fără parolă, rămași din etapa single-user, nu sunt
  luați în calcul. Conturile următoare primesc rolul `user`.
- Parolele sunt hash-uite cu bcrypt; nu sunt stocate sau returnate în
  clar.
- Autentificarea folosește JWT semnat cu `SECRET_KEY` din `.env`.
  Sesiunea are o durată lungă (`ACCESS_TOKEN_EXPIRE_MINUTES`, implicit
  5 256 000 minute = 10 ani), astfel încât utilizatorul să se
  autentifice o singură dată după instalare.
- `SECRET_KEY` trebuie păstrat neschimbat între deploy-uri. Dacă este
  regenerat, toate tokenurile devin invalide; scriptul de deploy îl
  generează doar când lipsește.
- Tokenul este păstrat în `flutter_secure_storage`, nu în preferințe
  obișnuite. La pornire, aplicația îl validează prin `/auth/me`; dacă nu
  există internet, folosește datele cache-uite ale contului.
- Un `401` primit în timpul utilizării nu deloghează imediat: aplicația
  confirmă sesiunea prin `/auth/me`. Doar un `401` confirmat șterge
  tokenul; o eroare de rețea păstrează sesiunea. Logout-ul explicit și
  dezinstalarea rămân singurele moduri normale de închidere a sesiunii.
- Backup-ul Android este dezactivat (`allowBackup="false"`), ca datele
  locale și sesiunea să nu fie restaurate automat după reinstalare.
- Fiecare utilizator vede doar propriile călătorii. Adminul vede
  propriile călătorii ca orice utilizator și are o pagină separată cu
  toate călătoriile.
- La logout tokenul este șters, tracking-ul este oprit dacă rulează, iar
  datele locale nesincronizate rămân pe dispozitiv.
- Călătoriile locale create înainte de autentificare sunt atribuite
  primului cont care se autentifică pe dispozitiv.

## 2. Unități și formule

| Mărime | Stocare | Afișare |
|---|---|---|
| Distanță | metri (`distance_meters`) | m sub 1 km, apoi km |
| Viteză | m/s (`*_speed_mps`) | km/h |
| Durată | secunde | h/m/s |

**Distanța** este suma distanțelor Haversine dintre punctele GPS
acceptate consecutive, cu excepția întreruperilor de semnal mai lungi de
60 s. Formula folosește raza medie a Pământului (6 371 000 m). Două
coordonate identice au distanță zero.

**Întreruperile de semnal** (TRIP-09) sunt perioadele mai lungi de 60 s
dintre două puncte măsurate consecutive. Pentru o întrerupere fără rută
reconstruită nu se adaugă distanță și nu se contorizează timp de
deplasare sau staționare: lipsa GPS-ului nu este transformată în
deplasare. Când întreruperea a fost reconstruită (TRIP-10), distanța
rutei estimate este adăugată la `estimatedDistanceMeters`, iar durata
întreruperii este raportată separat. `distanceMeters` rămâne suma dintre
distanța măsurată și cea estimată, iar ambele valori sunt disponibile
separat. Viteza medie a porțiunii estimate este
`estimatedDistanceMeters / estimatedGapSeconds`; ea nu se amestecă cu
viteza medie a porțiunilor măsurate.

**Durata totală** = `ended_at − started_at` (niciodată negativă).

**Timpul de deplasare** (STAT-04): un segment dintre două puncte
acceptate este considerat în deplasare dacă:

- diferența de timp este > 0 și ≤ 60 s;
- viteza implicită (`distanță / timp`) este ≥ 1 m/s (~3.6 km/h);
- distanța segmentului este ≥ 5 m (elimină zgomotul GPS).

Timpul de deplasare este suma duratelor segmentelor măsurate care
îndeplinesc condițiile. Durata întreruperilor reconstruite este raportată
separat și nu intră în timpul măsurat. Întreruperile de semnal mai lungi
de 60 s, rămase fără rută, nu sunt considerate nici deplasare, nici
staționare.

**Staționarea estimată** este suma segmentelor acoperite de GPS care nu
sunt în deplasare. Lipsa datelor GPS nu este transformată în
staționare. Valoarea afișată în detalii este o estimare.

**Viteza medie** = `distanță / timp de deplasare`. Am ales această
definiție pentru că opririle nu scad artificial viteza de condus.
Definiția alternativă (distanță / durată totală) nu este folosită.

**Viteza maximă** = cea mai mare viteză raportată de GPS dintre punctele
acceptate. Vitezele lipsă sunt ignorate. Nu se amestecă viteza GPS cu
viteza derivată din coordonate. Dacă toate valorile lipsesc, rezultatul
este 0.

**Viteza curentă** (afișarea live) este distanța Haversine cumulată pe
ultimele 10 secunde de puncte acceptate, împărțită la durata reală a
ferestrei. Nu depinde de `Position.speed`, care poate lipsi sau varia;
dacă există un singur punct, se folosește viteza raportată de GPS. Harta
live urmărește automat ultima poziție, iar ecranul afișează ora ultimei
poziții primite.

Statisticile se calculează o singură dată, la oprirea călătoriei, din
punctele salvate local; calculul este determinist și poate fi refăcut.

## 2.1 Reconstrucția rutei pe întreruperi de semnal (TRIP-10)

- Pentru fiecare întrerupere de semnal de maximum 6 ore, cu capetele la
  cel puțin 30 m distanță, aplicația cere ruta rutieră către serviciul
  public OSRM (`https://router.project-osrm.org`, configurabil prin
  `--dart-define=OSRM_BASE_URL=...`), profilul `driving`.
- Ruta este eșantionată aproximativ la fiecare 100 m (maximum 400 de
  puncte pe întrerupere). Timestamps sunt interpolate uniform între
  punctele limită, iar secvențele continuă după ultimul punct existent.
- Punctele au `is_estimated = true`, viteză și acuratețe `null`; sunt
  salvate local și trimise la backend. Nu sunt niciodată prezentate ca
  măsurători GPS.
- Distanța rutei estimate intră în distanța totală. Durata și viteza
  medie ale porțiunii estimate sunt calculate separat, din capătul unde
  semnalul s-a pierdut până la cel unde a revenit; ele nu modifică viteza
  medie și timpul de deplasare măsurate GPS. Viteza maximă rămâne doar
  din GPS.
- Dacă OSRM nu are rută sau răspunde cu o eroare definitivă,
  întreruperea rămâne fără linie. Dacă eroarea este temporară (rețea,
  429, 5xx), `route_pending` rămâne setat și reconstrucția se reîncearcă
  când revine internetul.
- Confidențialitate: coordonatele capetelor de întrerupere sunt trimise
  către serviciul public OSRM. Pentru un deployment propriu, setați
  `OSRM_BASE_URL` către un server OSRM intern. Serviciul public este
  destinat utilizării reduse; aplicația face maximum 10 cereri per run și
  păstrează rezultatul local.

## 3. Colectarea GPS

- `geolocator`, `LocationAccuracy.bestForNavigation`, interval de 2
  secunde și distanță minimă de 5 metri (`lib/config.dart`). Alegerea
  GPS-11 oferă o hartă live utilă; consumul de baterie este mai mare
  decât la 5 s/10 m și trebuie verificat pe dispozitiv (TEST-10).
- Se păstrează pentru fiecare punct: latitudine, longitudine, timestamp
  UTC, acuratețe, viteză (dacă există) și altitudine (dacă există).
- Pe Android, tracking-ul rulează într-un **foreground service**
  propriu (`flutter_foreground_task`), cu un isolate de fundal care
  citește GPS-ul și scrie punctele direct în SQLite. Serviciul are
  `stopWithTask=false`, wake lock și repornire automată, deci continuă
  și după ce aplicația este scoasă din bara de recente.
- Notificarea persistentă afișează distanța, viteza și durata, plus
  butonul **Oprește**. Oprirea din notificare finalizează călătoria;
  oprirea din ecranul aplicației trimite aceeași comandă serviciului.
- UI-ul și task-ul de fundal folosesc aceeași conexiune SQLite nativă.
  Task-ul **nu trebuie să închidă baza**: `close()` ar invalida baza și
  în aplicația principală (`database_closed`), ceea ce strica sync-ul și
  detaliile după oprirea din notificare. Conexiunea se închide doar la
  terminarea procesului.
- Pe telefoanele cu optimizări agresive (Huawei/Honor, Xiaomi) se cere
  exceptarea de la optimizarea bateriei la pornirea tracking-ului;
  fără ea, notificarea și serviciul pot fi înghețate după swipe.
- `geolocator` este folosit în isolate-ul de fundal fără propria
  notificare; FGT deține serviciul din prim-plan. Permisiunile sunt
  declarate în `android/app/src/main/AndroidManifest.xml`.
- Notificarea finală conține kilometrii și localitățile de start/sfârșit;
  tap-ul deschide detaliile. Localitățile sunt obținute prin geocoding
  invers Nominatim/OpenStreetMap, maximum două cereri per călătorie, cu
  cache, și sunt salvate local în `trips.start_place` / `end_place`.
  Coordonatele capetelor sunt trimise către Nominatim; pentru un
  deployment propriu se poate înlocui serviciul.
- Limitări: dacă utilizatorul forțează oprirea aplicației din setările
  Android, serviciul moare; la redeschidere călătoria rămasă activă
  poate fi continuată. Producătorii cu optimizări agresive de baterie
  pot opri serviciul; notificarea și wake lock-ul reduc riscul, dar nu
  îl elimină. Nu se inventează puncte pentru perioada în care
  tracking-ul nu a rulat.
- Tracking-ul este întotdeauna vizibil și poate fi oprit. Nu există
  tracking ascuns.
- Testarea pe un telefon Android real (ecran stins, background, swipe
  din recente, baterie) nu a fost efectuată în această etapă
  (GPS-08, GPS-09, GPS-10, GPS-12).

## 4. Filtrarea punctelor (GPS-07)

Un punct este respins dacă:

- latitudinea nu este în [-90, 90] sau longitudinea în [-180, 180];
- acuratețea depășește 50 m (acuratețea lipsă este acceptată);
- viteza raportată este negativă sau peste 100 m/s (~360 km/h);
- timestamp-ul nu este după punctul anterior (duplicat / ordine greșită);
- viteza implicită față de punctul acceptat anterior depășește
  100 m/s (salt GPS nerealist).

Punctele respinse rămân în SQLite cu `is_valid = 0` pentru diagnostic,
dar nu contribuie la statistici și nu se trimit la server. Pragul de
acuratețe și celelalte praguri sunt constante în `trip_stats.dart`.

## 5. Stările călătoriei

```text
active ──Stop──▶ completed ──▶ (sync)
   │
   ├──Anulare──▶ cancelled
   └── (rezervat) interrupted
```

- `active`: are `ended_at = NULL`; o singură călătorie activă permite
  aplicația și backend-ul.
- `completed`: are `ended_at` și statistici; poate fi sincronizată.
- `cancelled`: oprită intenționat; exclusă din statistici și din
  sincronizare.
- `interrupted`: definit pentru situații viitoare; în MVP, o călătorie
  întreruptă de sistem rămâne `active` până când utilizatorul alege
  continuarea sau finalizarea.

## 6. Baza de date locală (SQLite)

`trips`:

```text
id TEXT PK, started_at TEXT (UTC ISO-8601), owner_email TEXT,
ended_at TEXT NULL, status TEXT, distance_meters REAL,
average_speed_mps REAL, max_speed_mps REAL,
moving_duration_seconds INTEGER, total_duration_seconds INTEGER,
sync_state TEXT, sync_error TEXT, route_pending INTEGER,
start_place TEXT NULL, end_place TEXT NULL
```

Interogările locale filtrează după `owner_email`, astfel încât mai multe
conturi de pe același dispozitiv să nu-și vadă reciproc călătoriile.

`points`:

```text
id TEXT PK, trip_id TEXT FK -> trips(id) ON DELETE CASCADE,
latitude REAL, longitude REAL, speed_mps REAL NULL,
accuracy_meters REAL NULL, altitude_meters REAL NULL,
recorded_at TEXT (UTC ISO-8601), sequence_number INTEGER,
is_valid INTEGER, is_estimated INTEGER,
UNIQUE(trip_id, sequence_number)
```

Schema locală este la versiunea 4; migrarea adaugă
`trips.route_pending`, `points.is_estimated`, apoi
`trips.start_place` / `trips.end_place`. Punctele sunt citite în ordine
cronologică, apoi după secvență.

Datele persistă după închiderea aplicației. O călătorie activă este
recuperată la pornire (TRIP-04, TRIP-06).

## 7. Sincronizarea (OFF-04..OFF-07)

- Cererile private trimit `Authorization: Bearer <token>`; un token
  lipsă, invalid sau expirat produce `401`.
- ID-urile călătoriei și ale punctelor sunt UUID generate pe telefon,
  deci retrimiterea nu creează duplicate.
- Serverul asociază călătoria cu utilizatorul din token, nu cu un
  `user_id` trimis de client.
- Ordinea cererilor: `POST /trips` → loturi de maximum 200 de puncte
  valide → `POST /trips/{id}/complete`.
- Serverul ignoră punctele deja existente (după ID) și refuză
  secvențele duplicate pentru aceeași călătorie.
- Starea de sincronizare a călătoriei: `pending`, `syncing`, `synced`,
  `failed`. O eroare păstrează datele local și afișează opțiunea de
  reîncercare.
- Sincronizarea se reia automat când revine conexiunea, la pornirea
  aplicației și manual. Erorile nu produc bucle infinite.
- Datele locale nu sunt șterse după sincronizare, ca istoricul și
  traseul să fie disponibile offline. Curățarea (OFF-08) este amânată.

## 8. API

Toate rutele sunt sub `/api/v1`:

| Metodă | Rută | Rol |
|---|---|---|
| GET | `/health` | verificare server (public) |
| POST | `/auth/register` | creare cont (public) |
| POST | `/auth/login` | token JWT (public) |
| GET | `/auth/me` | contul curent |
| POST | `/trips` | creare idempotentă după ID, pentru utilizatorul curent |
| GET | `/trips` | doar călătoriile utilizatorului curent |
| GET | `/trips/{id}` | metadate și statistici (doar proprietarul) |
| GET | `/trips/{id}/points` | punctele (doar proprietarul) |
| POST | `/trips/{id}/points/batch` | 1..500 puncte, idempotent, cu `is_estimated` |
| POST | `/trips/{id}/complete` | finalizare idempotentă; permite actualizarea statisticilor după reconstrucție |
| DELETE | `/trips/{id}` | ștergere cu punctele asociate |
| GET | `/admin/trips` | toate călătoriile, doar pentru `admin` |
| GET | `/admin/trips/{id}/points` | punctele oricărei călătorii, doar `admin` |

Un utilizator normal primește `403` pe rutele `/admin/*`. Accesul la o
călătorie a altui utilizator prin rutele normale returnează `404`.

Backend-ul validează coordonatele, viteza, dimensiunea lotului și
timestamp-urile (cu fus orar obligatoriu). Nu returnează stack trace-uri.
Documentația este generată automat la `/docs`.

## 9. Hartă

- OpenStreetMap prin `flutter_map`, fără cheie API.
- Atribuirea „OpenStreetMap contributors” este afișată pe hartă.
- Tile-urile necesită internet; dacă lipsesc, restul detaliilor
  călătoriei rămân vizibile.
- Se folosește un user agent identificabil, conform politicii OSM.
- În timpul călătoriei active, harta live afișează traseul punctelor
  valide, poziția curentă, markerul de start și un buton de centrare.
  Harta se actualizează doar când sosesc puncte noi; cronometrul are
  propriul ciclu de reconstrucție.
- Tile-urile folosesc un provider anulabil, iar camera se deplasează
  animat (~900 ms) între poziții, ca să nu mai sară. Rămâne
  `flutter_map` cu tile-uri raster OSM; Mapbox necesită token/cost, iar
  o migrare la MapLibre vectorial este posibilă ulterior, separat.
- Fără internet, tile-urile hărții nu se încarcă, dar punctele GPS și
  traseul continuă să fie salvate local; harta nu blochează tracking-ul.
- Traseul este împărțit în segmente. Nu se desenează nicio linie peste
  o întrerupere de semnal nereconstruită. Segmentele estimate sunt
  desenate punctat, cu portocaliu, față de segmentele măsurate, care
  rămân continue.
- În detaliile unei călătorii finalizate, startul și sosirea sunt
  marcate distinct, folosind primul și ultimul punct valid.
- Ecranul Cont afișează starea permisiunilor de locație și notificări
  și oferă acces la setările aplicației.

## 10. Dezvoltare și hot reload

- Fiecare tichet se lucrează pe un branch separat și se merge în `main`
  numai după ce testele relevante trec.
- Pentru testarea pe tabletă prin USB, backend-ul rulează pe un port
  liber (în mediul curent 8010) și se folosește:
  `adb reverse tcp:8010 tcp:8010`.
- `scripts/dev_hot_reload.ps1` pornește `flutter run` în fundal și
  citește comenzi din `mobile/car_tracker_app/.hot_reload_cmd`
  (`reload`, `restart`, `quit`). Modificările structurale de arbore de
  widget-uri necesită `restart`, nu doar `reload`.

## 11. Verificări efectuate

- Backend: 55 teste trec pe SQLite, inclusiv înregistrare, login,
  roluri, izolare între utilizatori, token expirat, puncte estimate și
  actualizarea statisticilor după reconstrucție. Migrația 0003 a rulat
  cu succes pe PostgreSQL-ul local și, la deploy-ul din 2026-11-26, pe
  PostgreSQL-ul din cloud; serviciul a pornit cu `is_estimated` în
  schema OpenAPI.
- Mobil: `flutter analyze` fără probleme; 57 teste unitare trec,
  inclusiv pentru întreruperi de semnal, rută estimată, viteză curentă,
  persistența sesiunii și localitățile de start/sfârșit. Build-ul
  Android release trece cu serviciul de fundal și notificările.
- Corecturile EPIC 16 sunt acoperite de teste unitare/API.
- Verificat pe tableta TXZ-W09 (Android 12) la 2026-11-28: sesiunea
  persistă după repornire; notificarea continuă să se actualizeze după
  swipe din recente (41 s → 1 min 11 s); oprirea din notificare
  finalizează călătoria; notificarea finală apare cu km și localități;
  tap-ul deschide detaliile, iar localitățile apar în pagină; sync-ul
  funcționează după fix-ul `database_closed`; oprirea fără internet
  salvează local, marchează sync eșuat, iar sync-ul reușește automat
  după reconectare; dialogul de optimizare a bateriei apare.
- **Neverificat pe teren**: deplasarea reală cu GPS outdoor (punctele
  live și harta în mișcare), colectarea offline în mișcare (în avion,
  în interior, nu a existat fix GPS), reconstrucția unei pierderi reale
  de semnal și consumul de baterie pe durată lungă.
- Pe tabletă: ecranul de login, permisiunea de locație, tracking-ul,
  notificarea persistentă, baza SQLite locală și detaliile cu hartă au
  fost verificate.
- Harta live, marker-ele de start/poziție curentă și cardul de
  permisiuni au fost implementate și trec analiza statică/testele, dar
  nu au fost încă verificate vizual pe dispozitiv.
- **Neverificat**: înregistrarea și navigarea în pagina de admin pe
  tabletă, tracking cu ecranul stins în mișcare, comportamentul offline,
  recuperarea după oprirea forțată, consumul de baterie, comportamentul
  pe alte versiuni Android.

## 12. Sugestii externe evaluate

Sugestiile primite (Mapbox, PostGIS, map matching, servicii plătite) au
fost analizate și s-a păstrat varianta simplă:

- **Adoptat:** SQLite ca sursă locală, sincronizare în loturi,
  foreground service dedicat (`flutter_foreground_task`), rutare OSRM
  pentru golurile de semnal și geocoding invers pentru localități.
- **Neacceptat deocamdată:** Mapbox/MapTiler (necesită cheie și cost),
  `flutter_background_geolocation` (licență comercială), PostGIS și map
  matching pe tot traseul (complexitate fără cerință concretă),
  OSRM self-hosted (demo-ul public este suficient pentru teste) și
  cache-ul offline de tile-uri (se poate adăuga ulterior).
- Motivul: KISS și evitarea serviciilor plătite; funcționalitățile
  cerute sunt acoperite de stiva existentă.
