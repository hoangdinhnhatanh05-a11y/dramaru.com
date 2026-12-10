# AGENTS.md

DramaRU: vertical short-drama service for Russia. Three clients share one self-hosted Supabase backend.
Human docs are in Vietnamese (`README.md`, `docs/`); legal texts are Russian (`docs/legal/ru/`).
Commits use Conventional Commits in English (`feat(web): …`, `fix(reco): …`).

## Layout
- `app/`: Flutter iOS + Android (Dart package `phim_ngan_ai`, forked from BytePlus VideoOne). Entry `lib/main.dart` → `lib/src/app.dart`; build flags in `lib/src/config.dart`.
- `backend/`: Supabase CLI project (`project_id = phim-ngan-ai`, Postgres 17). SQL in `supabase/migrations/`, Deno Edge Functions in `supabase/functions/` (`tkassa-init`, `tkassa-notify`, `hls`, `admin-upload`, `iap-verify`, shared code in `_shared/`).
- `web/`: static vanilla HTML/CSS/ES modules built into `web/dist` (no server code, no framework). Admin panel is `web/src/pages/admin.html` (`/admin/`).
- `deploy/`: Docker Compose stack for the production VM (`/opt/stacks/dramaru.com`), plus `push/` and `media-sync/` Node workers with their own `package.json` and tests.
- `static_analysis_semgrep_1/`, `reelshort/`, `screenshots/`: review notes, a metadata scraper and store screenshots. Not part of the runtime.

## Tooling
- Scripts are bash and the docs assume macOS (`/Volumes/MSI/...` Xcode path). On Windows, use Git Bash or WSL for `npm run setup:local`, `videos:prepare`, `deploy/scripts/*.sh` and `app/tool/build-server-test.sh`.
- Install `web/` dependencies with `npm ci --ignore-scripts`. Versions are pinned on purpose.
- There is no CI. Run the relevant checks yourself.

## Local stack
```bash
cd backend && npm install && npm run setup:local   # once: writes supabase/functions/.env.local
npm run start          # Supabase with realtime/storage/imgproxy/logflare/vector/supavisor excluded
npm run functions      # separate terminal; T-Kassa runs in autoconfirm mode (no real checkout)
cd web && npm run build && npm run serve           # http://127.0.0.1:8080 (use 127.0.0.1, not localhost)
cd app && flutter run --dart-define-from-file=env/local.json
```
- Studio runs at :54323 and Mailpit (login OTP codes) at :54324.
- Without `web/config.json`, `web/build.mjs` reads URL and keys from the local Supabase stack.
- The Android emulator needs `env/local-android.json` (uses `10.0.2.2`). `env/*.json` files other than `*.example.json` are gitignored and created per developer.

## Tests
- Web: `cd web && npm test` runs Node `--test` with Linkedom DOM. For one file: `node --experimental-vm-modules --test tests/watch.test.mjs`. `tests/e2e.mjs` needs Playwright installed outside the repo (see the file header).
- App: `cd app && flutter analyze && flutter test` (one file: `flutter test test/feed_service_test.dart`). Integration tests need a simulator, the local backend and `--dart-define=TEST_SERVICE_ROLE_KEY=...` (see `README.md`).
- Backend `.mjs` and `.sql` tests run against the local Docker DB container `supabase_db_phim-ngan-ai` through `docker exec ... psql`. They never take a remote URL. Use `npm run test:reco|test:reco-feedback|test:related|test:ranking|test:payments|...` and `npm run eval:reco` from `backend/package.json`.
- `.sql` tests without an npm script assume a transaction that is rolled back. Some files include their own `begin;`; for those that don't, run:
  `docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 -c 'begin' -f - -c 'rollback' < tests/<name>.sql`
- `test:payments` also needs Deno. Deploy workers: `npm test` in `deploy/push` or `deploy/media-sync`; `deploy/tests/` holds Python tests.

## Database and migration gotchas
- Name migrations `YYYYMMDDHHMMSS_name.sql`. Production applies them with `deploy/scripts/apply-migrations.sh`, which wraps each file in one transaction. Do not put `BEGIN`/`COMMIT` or `CREATE INDEX CONCURRENTLY` in a migration.
- PostgREST loads pg-safeupdate, so `DELETE`/`UPDATE` without `WHERE` fails when called over the API, even inside `security definer` functions. psql (migrations and tests) does not load it, so the bug won't show up in tests. Write `where true` explicitly.
- Functions use `security definer set search_path = ''`. Schema-qualify every name (`public.x`).
- Business numbers live in the `app_settings` table and VIP/coin packages and prices in `store_products`. Change them through data, not code.

## Product rules that are easy to break
- iOS is a "reader" app (App Store 3.1.3(a)). With `IOS_READER_MODE=true` it must show no prices, store, coin purchases or links to buy. Locked episodes show only the VIP notice. Web pages under `/doc/...` (linked from iOS) must not link to purchase pages; the build enforces this.
- iPhone never shows 18+ titles. On Android and web, 18+ stays hidden until the viewer confirms their age. RPCs take `p_include_adult`.
- Prices, orders and entitlements are decided only on the server (`create_payment_order`, `tkassa-notify` with signature check). Clients send only a product code.
- 152-ФЗ: neither the app nor the web may call foreign hosts at runtime, and no third-party CDNs. JS libraries are copied into `dist`. All URLs come from `SITE_URL`/`SUPABASE_URL`.
- 168-ФЗ: user-facing Russian copy uses Cyrillic words («ВИП», «почта»), not Latin.
- Web XSS policy: insert data with `textContent`, never `innerHTML`. Strict CSP with no inline scripts.
- Subtitles are always on (no off switch in app or web); viewers choose the subtitle language separately from the dub language (`profiles.subtitle_lang`, `set_my_media_language(p_lang, p_subtitle_lang)`).
- Never put the `service_role`/`sb_secret_` key, T-Kassa password or SMTP credentials in `web/config*.json` or `app/env/*.json`. `web/build.mjs` rejects them and scans its output for them.

## App specifics
- Strings: edit `lib/src/localization/app_ru.arb` (Russian only, `nullable-getter: false`). The generated `app_localizations*.dart` files are committed, so regenerate them (`flutter gen-l10n`) and commit them too. Tests find widgets by ARB strings or Keys.
- Android push: `src/fcm` vs `src/nofcm` is picked by whether `android/app/google-services.json` exists (gitignored).
- iOS simulator builds must stay code-signed. `--no-codesign` breaks Keychain (`-34018`, white screen).
- Bump the version in `pubspec.yaml` (`1.1.0+11` format) as its own `chore(app)` commit.
- Video feed: `VideoController` notifies listeners only on coarse state changes; per-tick UI (slider, captions, age mark) listens to `controller.progress`. Preloading is driven by `PlayerController.focusOn` (current first, then next), not by `itemBuilder`. Feed audit and roadmap: `docs/video-feed-feasibility.md`.
- Feed → series: the feed lends its buffered `VideoController` to the series player (`PlayerController.lend` / `adopt` / `takeBack`); a lent controller must never be paused, released or disposed by its owner.
- Android playback uses the vendored `app/packages/video_player_android` (upstream 2.12.2 + Media3 disk cache keyed without the CDN signature and a standby-capped `LoadControl`; see `app/packages/video_player_android/PATCHES.md`). `.m3u8` playlists are never disk-cached. When bumping `video_player`, re-copy upstream, re-apply the patch, and run `cd app/android && ./gradlew :video_player_android:testDebugUnitTest --tests 'io.flutter.plugins.videoplayer.DramaruCachePolicyTest'`.

## Deploy (production)
- On the VM: `backup.sh --local-only` → `git pull --ff-only` → `docker compose up -d` → `scripts/apply-migrations.sh` → `scripts/deploy-functions.sh`. Full steps are in `deploy/dramaru.com.md`.
- The web is built locally (`npm run build:release` or `--config config.prod.json`) and rsynced to `/srv/dramaru.com/web-domain/`. `--release` fails on legal drafts (`ЧЕРНОВИК`, `[ЗАПОЛНИТЬ`).
- Never run `docker compose down -v` or regenerate JWT secrets/passwords on a database that already holds data.
