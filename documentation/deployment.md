# Deploy în cloud

Backend-ul poate rula pe orice host Docker. Sunt pregătite două variante
simple: **Railway** și **Render**. Ambele oferă HTTPS automat și
PostgreSQL gestionat.

> Deploy-ul necesită contul tău pe platformă. Codul este pregătit, dar
> crearea contului și autorizarea repository-ului sunt pași manuali.

## Varianta A — Railway

Potrivită dacă ai deja cont/credit de la hackathon.

1. Intră pe <https://railway.app> și autentifică-te cu GitHub.
2. **New Project → Deploy from GitHub repo** și alege repository-ul
   proiectului. Dacă repo-ul este privat, autorizează accesul.
3. Repository-ul conține un `Dockerfile` și un `railway.json` la
   rădăcină, deci nu mai este nevoie să setezi Root Directory. Dacă
   serviciul a fost creat deja cu Root Directory = `backend`, există și
   `backend/Dockerfile` și funcționează la fel.
4. Adaugă o bază de date: **New → Database → PostgreSQL**.
5. În serviciul aplicației, adaugă variabilele:
   - `DATABASE_URL` = referința către PostgreSQL
     (`${{Postgres.DATABASE_URL}}`);
   - `SECRET_KEY` = o valoare aleatoare generată cu
     `python -c "import secrets; print(secrets.token_urlsafe(48))"`;
   - `ACCESS_TOKEN_EXPIRE_MINUTES` = `5256000` (10 ani; sesiunea ține
     până la dezinstalarea aplicației).
   - Nu regenerați `SECRET_KEY` la deploy-uri ulterioare: fiecare
     schimbare invalidează toate tokenurile și deloghează utilizatorii.
     `scripts/railway_setup.ps1` păstrează valoarea existentă.
6. **Settings → Networking → Generate Domain**.
7. Verifică `https://<domeniu>/api/v1/health` și
   `https://<domeniu>/docs`.

Notă: Railway oferă un credit de trial; pentru consum îndelungat poate
fi nevoie de un plan plătit. Verifică creditul din cont.

## Varianta B — Render

1. Intră pe <https://render.com> și autentifică-te cu GitHub.
2. **New → Blueprint**, alege repository-ul proiectului și aplică
   `render.yaml` din rădăcină.
3. Blueprint-ul creează serviciul Docker și baza PostgreSQL.
4. După deploy, copiază URL-ul serviciului și verifică
   `https://<serviciu>/api/v1/health`.

Planul free al serviciului web intră în sleep după inactivitate și
pornește lent la prima cerere. Verifică disponibilitatea planului free
pentru PostgreSQL în contul tău; dacă nu este disponibil, creează o bază
PostgreSQL (Render, Neon, Supabase) și setează `DATABASE_URL` manual.

## Orice alt host Docker

Sunt necesare doar:

- imagine construită din `backend/Dockerfile`;
- variabilele `DATABASE_URL` (PostgreSQL) și `SECRET_KEY`;
- portul oferit de platformă în `PORT` (Dockerfile-ul îl folosește);
- HTTPS în fața serviciului.

Migrațiile Alembic rulează automat la pornirea containerului.

## Instanța de test curentă

- API: <https://car-stats-tracking-production.up.railway.app>
- Pagina de instalare: <https://car-stats-tracking-production.up.railway.app/download>
- Hosting: Railway, plan trial. Nu este un mediu de producție și poate
  fi oprit după testare.
- Actualizat la 2026-11-28 cu tracking persistent după swipe, notificări,
  corectura bazei SQLite partajate, exceptarea de la optimizarea
  bateriei și harta cu animație/tile-uri anulabile, versiunea `1.1.1+3`
  (56 094 337 bytes, SHA-256
  `32fb12f1529f4b47e175f4f0e20cca786d66c70b33fb949b9c19737f00637c81`).
  `/download`, `/api/v1/health` și `/openapi.json` au fost verificate.

## Actualizarea instanței după EPIC 16

Corecturile pentru sesiune, GPS live și rutele estimate au nevoie de un
**redeploy al backend-ului**, nu doar de un APK nou:

1. Rulează din nou scriptul, cu un token Railway valid:
   ```bash
   powershell -ExecutionPolicy Bypass -File scripts\railway_setup.ps1
   ```
   Scriptul păstrează `SECRET_KEY` existent (nu deloghează utilizatorii)
   și setează `ACCESS_TOKEN_EXPIRE_MINUTES=5256000`.
2. La pornire, containerul rulează migrația `0003_estimated_points`,
   care adaugă `gps_points.is_estimated`.
3. APK-ul din `backend/static/car-tracker-test.apk` este deja
   reconstruit pentru adresa cloud. După deploy, `/download` servește
   versiunea nouă; hash-ul este în instrucțiunile de pe Desktop.
4. Verifică `/api/v1/health`, `/download` și `/docs`, apoi autentifică-te
   și repornește aplicația: sesiunea trebuie să rămână activă.
5. Reconstrucția rutelor folosește serviciul public OSRM, deci
   telefonul are nevoie de internet pentru această etapă. Fără internet,
   întreruperea rămâne marcată și este reîncercată ulterior.

Pentru backend-ul local, repornește procesul după modificarea
`backend/.env`, ca `ACCESS_TOKEN_EXPIRE_MINUTES` să fie recitit.

## După deploy

1. Backend-ul are baza de date goală; **primul cont înregistrat devine
   admin**. Înregistrează întâi contul proprietarului, înainte de a
   împărți aplicația cu testerii.
2. Reconstruiește APK-ul cu adresa cloud:
   ```bash
   flutter build apk --release \
     --dart-define=API_BASE_URL=https://<domeniu>/api/v1
   ```
3. Datele locale din PostgreSQL-ul de pe calculator **nu se migrează
   automat**. Pentru test este suficientă o bază nouă; migrarea se poate
   face separat cu `pg_dump`/`pg_restore`.
4. Linkul de instalare trebuie să fie găzduit tot în cloud (pagină
   statică + APK), ca să nu depindă de calculatorul local.
