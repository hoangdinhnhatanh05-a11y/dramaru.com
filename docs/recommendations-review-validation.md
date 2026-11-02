# Báo cáo sửa sau review gợi ý cá nhân hóa — 02/11/2026

Nhánh `feat/personal-recommendations`. Commit mốc prompt `3a792c3` được tạo trước khi sửa code.
Chỉ dùng DB local `supabase_db_phim-ngan-ai`, không reset dữ liệu, không push/merge.
Migration `20261102000100_personal_recommendations.sql` và `deploy/.env.example` giữ nguyên byte.

## Sáu mục đã sửa

1. `FeedProgressPolicy`: dưới 5 giây thực phát không ghi kể cả force; từ 5 đến dưới 30 giây
   chưa open chỉ ghi `record_feed_view`; open hoặc ≥30 giây thì ghi `save_progress`, vẫn
   phải đạt 5 giây. Có chu kỳ 10 giây thực phát và lần cuối khi rời phim. SQL dùng chung
   `_upsert_episode_view`; preview không tạo/cập nhật watch_history.
2. Web gọi đúng một RPC công khai `get_related_dramas`, không tải toàn catalog. App dùng
   `get_related_dramas_for_me`; cùng helper xếp hạng, chỉ RPC cá nhân loại phim hoàn tất
   khi được phép cá nhân hóa. Đã kiểm tra quyền anon, thứ tự còn lại và opt-out.
3. `_reco_enabled` kiểm tra bản ghi mới nhất của cả recommendations và pd_processing.
   Rút một trong hai xóa signals/prefs trong cùng advisory lock/transaction; đồng ý lại
   một loại không vượt qua loại kia đang tắt. Giữ nguyên các nhánh khác của record_consent.
4. GenreGate dùng dấu cache riêng mỗi account trước RPC; server onboarded=true được cache.
   Timeout 3 giây, lỗi/timeout vào app; không áp dụng kết quả chậm từ account trước.
5. `open:1` cộng một lần mỗi phim, có decay 30 ngày. Migration chỉ thêm khóa nếu đang thiếu,
   không thay cấu hình open đã có. Test mở 50 lần không tăng điểm và 30 ngày giảm một nửa.
6. Tài liệu giải thích rủi ro nhiều tài khoản khách/CGNAT; rate limit vẫn 100/IP/giờ.
   Snippet admin chỉ đọc để tìm account mới có nhiều tập được đếm hôm nay, không tự khóa/xóa.

## Commit

| Mục | Commit | Nội dung |
|---|---|---|
| 1 | `798e78d` | Preview feed / Continue: `fix(reco): separate feed previews from continue watching` |
| 2 | `1a76d0d` | RPC liên quan public / cá nhân: `fix(reco): split public and personal related drama endpoints` |
| 3 | `bc1087f` | Rút đồng ý đầy đủ: `fix(reco): honor withdrawal of personal data consent` |
| 4 | `928ca09` | Cache onboarding: `fix(app): bypass genre onboarding RPC for cached accounts` |
| 5 | `16165bb` | Điểm open: `fix(reco): score feed opens once with time decay` |
| 6 | Commit chứa báo cáo này | Rủi ro / truy vấn admin / báo cáo: `docs(reco): document guest abuse risk and add admin audit query` |

Mỗi mục đúng một commit; phần sửa style của mục 1 đã được gộp vào cùng commit.

## Migration

`backend/supabase/migrations/20261102000200_reco_review_fixes.sql` chứa toàn bộ thay đổi SQL,
định nghĩa lại đầy đủ thân hàm bằng CREATE OR REPLACE. Đã áp dụng một lần qua CLI --local.
Trước đó, các kiểm tra từng bước chạy migration trong transaction và rollback, không đánh dấu
migration đã áp dụng và không lưu fixture. Hàm nội bộ không có EXECUTE cho client; chỉ RPC
liên quan công khai dành cho anon, các RPC cá nhân/ghi dành cho authenticated.

## Kết quả lệnh và output thực tế

Các khối dưới trích output thực tế; log đầy đủ nằm ở đường dẫn local được dẫn kèm.

### `cd backend && npm run start` — đạt, exit 0

```text
> supabase start -x realtime,storage-api,imgproxy,logflare,vector,supavisor
Stopped services: [supabase_realtime_phim-ngan-ai supabase_storage_phim-ngan-ai supabase_imgproxy_phim-ngan-ai supabase_edge_runtime_phim-ngan-ai supabase_analytics_phim-ngan-ai supabase_vector_phim-ngan-ai supabase_pooler_phim-ngan-ai]
```

### `npx --no-install supabase migration up --local` — đạt, exit 0

```text
Connecting to local database...
Applying migration 20261102000200_reco_review_fixes.sql...
{"applied":["/Volumes/MSI/phim ngắn AI/backend/supabase/migrations/20261102000200_reco_review_fixes.sql"],"message":"Migrations applied"}
```

[Log đầy đủ](/tmp/dramaru-reco-review-migration.log)

### `npm run test:reco` — đạt, exit 0

```text
(1 row)

ANALYZE
ANALYZE
ANALYZE
                                      QUERY PLAN                                       
---------------------------------------------------------------------------------------
 Result  (cost=0.00..0.26 rows=1 width=32) (actual time=22.399..22.399 rows=1 loops=1)
   Buffers: shared hit=1811
 Planning Time: 0.014 ms
 Execution Time: 22.409 ms
(4 rows)

                                      QUERY PLAN                                       
---------------------------------------------------------------------------------------
 Result  (cost=0.00..0.26 rows=1 width=32) (actual time=21.077..21.078 rows=1 loops=1)
   Buffers: shared hit=1373
 Planning Time: 0.004 ms
 Execution Time: 21.081 ms
(4 rows)

DO
ROLLBACK
PASS: feed-only progress, public/private related, full consent withdrawal, open scoring/decay, ranking, exclusions, seasons, counting, limits, RLS and benchmark; fixtures rolled back.
```

[Log đầy đủ](/tmp/dramaru-reco-review-reco.log)

Fixture benchmark thêm 1.000 phim và 10.000 episode_views cùng một user (ngoài 11 phim chức năng).
Feed **22,409 ms**, «Для вас» **21,081 ms**; dưới mục tiêu khoảng 50 ms trên máy local.
Có kiểm tra cả feed preview không vào lịch sử, save_progress vẫn vào «Продолжить»,
withdrawal đầy đủ, quyền, open một lần và decay, cùng các regression cũ.

### `npm run test:related` — đạt, exit 0

```text
ROLLBACK
PASS: public/anon related, private opt-out and completed filtering, preserved ranking, publication/age filters, franchise deduplication, bounded metadata and empty results; all fixtures rolled back.
```

[Log đầy đủ](/tmp/dramaru-reco-review-related.log)

### `npm run test:notifications` — đạt, exit 0

```text
PASS: reward availability matches the server reset, existing reward fields preserved, unauthenticated calls denied
PASS: notification targets resolve only current published metadata; hidden/deleted dramas return null
Cleaned temporary notification fixtures and account.
```

[Log đầy đủ](/tmp/dramaru-reco-review-notifications.log)

### `npm run test:android` — đạt, exit 0

```text
00:30 +1: All tests passed!
PASS: Android report reached the admin queue with the correct episode platform.
Removed the temporary account, report and test credentials.
PASS: Android parity checks complete. Reinstall the normal app after this test.
```

[Log đầy đủ](/tmp/dramaru-reco-review-android.log)

### `DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer npm run test:reader-return` — đạt, exit 0

```text
00:08 +1: All tests passed!
PASS: returning to the app refreshed VIP and played the previously locked episode without spending coins.
Removed only the temporary reader account, drama and test credentials. Reinstall the normal simulator app.
```

[Log đầy đủ](/tmp/dramaru-reco-review-reader.log)

Android chạy trên emulator-5554; iOS chạy trên iPhone18Pro simulator đã boot.
Hai harness dọn account/fixture của chúng, không dùng thanh toán thật.

### `flutter test --no-pub test/feed_progress_policy_test.dart --reporter expanded` — đạt, exit 0

```text
00:00 +0: loading /Volumes/MSI/phim ngắn AI/app/test/feed_progress_policy_test.dart
00:00 +0: under five actual seconds never writes, even opened or forced
00:00 +1: five to thirty seconds only records the episode, at ten-second intervals
00:00 +2: force writes one final eligible preview without promoting it
00:00 +3: thirty seconds immediately promotes to continue watching
00:00 +4: open promotes an eligible preview immediately; early open waits until five seconds
00:00 +5: All tests passed!
```

[Log đầy đủ](/tmp/dramaru-reco-review-policy.log)

### `flutter test --no-pub test/genre_gate_test.dart --reporter expanded` — đạt, exit 0

```text
00:00 +0: loading /Volumes/MSI/phim ngắn AI/app/test/genre_gate_test.dart
00:00 +0: cached account enters immediately without calling the RPC
00:00 +1: server onboarded flag is cached and skips RPC on next mount
00:00 +2: a different account cannot reuse a cached onboarding flag
00:00 +3: slow RPC stops blocking after three seconds without caching a failure
00:00 +4: network failure enters the app and retries on another launch
00:00 +5: late result from a previous account cannot set the new account cache
00:00 +6: All tests passed!
```

[Log đầy đủ](/tmp/dramaru-reco-review-genre.log)

### `cd app && flutter test --no-pub --reporter expanded` — đạt, 65 tests, exit 0

```text
00:08 +63: /Volumes/MSI/phim ngắn AI/app/test/reader_account_link_test.dart: profile link contains the domain, is underlined and refreshes access after returning
00:08 +64: /Volumes/MSI/phim ngắn AI/app/test/reader_account_link_test.dart: profile shows no outbound link without StoreKit eligibility
00:08 +65: All tests passed!
```

[Log đầy đủ](/tmp/dramaru-reco-review-flutter.log)

Lần gọi Flutter đầu dừng ở bước tải dependency, sau khi hủy in `Failed to update packages.`.
Không có dependency mới; dùng --no-pub để chạy toàn bộ tests với dependency đã có.
Bản sao ASCII chuẩn bị được bằng `flutter pub get --offline` (exit 0). Các harness thiết bị
vẫn chạy lệnh Flutter thông thường của repo và đã đạt.

### `flutter analyze --no-pub (bản sao ASCII)` — exit 1 do 21 info có sẵn; 0 error, 0 warning

```text
Analyzing dramaru-reco-review-analyze...                        

   info • 'anonKey' is deprecated and shouldn't be used. Use publishableKey instead. anonKey will be removed in a future major version. Try replacing the use of the deprecated member with the replacement • lib/main.dart:36:5 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/pages/profile_page.dart:424:43 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/pages/store_page.dart:280:46 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/pages/store_page.dart:282:22 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/pages/store_page.dart:283:22 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/pages/store_page.dart:392:31 • deprecated_member_use
   info • Don't use 'BuildContext's across async gaps. Try rewriting the code to not use the 'BuildContext', or guard the use with a 'mounted' check • lib/src/solutions/minidrama/pages/drama_player.dart:85:25 • use_build_context_synchronously
   info • The constant name 'AVATAR_NUMBER' isn't a lowerCamelCase identifier. Try changing the name to follow the lowerCamelCase style • lib/src/solutions/minidrama/utils/avatar.dart:2:7 • constant_identifier_names
   info • The constant name 'ERROR_INSUFFICIENT_COINS' isn't a lowerCamelCase identifier. Try changing the name to follow the lowerCamelCase style • lib/src/solutions/minidrama/utils/request.dart:7:7 • constant_identifier_names
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/common/coin_badge.dart:20:32 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/resolution_setting.dart:30:47 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/resolution_setting.dart:50:44 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/speed_setting.dart:31:47 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/speed_setting.dart:50:44 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/vertical_player.dart:266:47 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/video_control.dart:60:44 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/solutions/minidrama/widgets/drama_player/video_control.dart:61:60 • deprecated_member_use
   info • Unnecessary use of string interpolation. Try replacing the string literal with the variable name • lib/src/solutions/minidrama/widgets/vertical_page/recommend_bar.dart:160:27 • unnecessary_string_interpolations
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/widgets/checkin.dart:125:23 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/widgets/checkin.dart:126:31 • deprecated_member_use
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/widgets/favorite_button.dart:57:31 • deprecated_member_use

21 issues found. (ran in 2.2s)
```

[Log đầy đủ](/tmp/dramaru-reco-review-analyze-final.log)

### `flutter analyze --no-pub --no-fatal-infos` — đạt, exit 0

```text
   info • 'withOpacity' is deprecated and shouldn't be used. Use .withValues() to avoid precision loss. Try replacing the use of the deprecated member with the replacement • lib/src/widgets/favorite_button.dart:57:31 • deprecated_member_use

21 issues found. (ran in 2.5s)
```

[Log đầy đủ](/tmp/dramaru-reco-review-analyze-nonfatal.log)

Bản sao ở `/tmp/dramaru-reco-review-analyze/`, rsync bỏ ios/android/build/.dart_tool.
Lần analyze đầu có thêm hai info về dấu ngoặc ở code mới; đã sửa và gộp vào commit mục 1.
21 info còn lại là deprecated/style/use_build_context_synchronously trong code có sẵn.

### `cd web && npm test` — đạt, 19 tests, exit 0

```text
✔ real player module records only after five played seconds, not on playing or seeking (4.1335ms)
ℹ tests 19
ℹ suites 0
ℹ pass 19
ℹ fail 0
ℹ cancelled 0
ℹ skipped 0
ℹ todo 0
ℹ duration_ms 258.169291
```

[Log đầy đủ](/tmp/dramaru-reco-review-web.log)

### `cd web && npm run build` — đạt, exit 0

```text
> node build.mjs

config: local Supabase stack (no web/config.json)
built web/dist (v=37f4063aad, api http://127.0.0.1:54321)
warning: legal drafts are not final yet: terms-offer.md, privacy-policy.md, consent.md, recommendation-rules.md, age-rating.md
```

[Log đầy đủ](/tmp/dramaru-reco-review-web-build.log)

### `Snippet admin: kiểm tra bằng fixture local trong transaction` — đạt, exit 0

```text
DO
ROLLBACK
PASS: suspicious-account snippet flags the new 100-play account, excludes 99-play and 48-hour-old accounts; fixtures rolled back.
```

[Log đầy đủ](/tmp/dramaru-reco-review-snippet.log)

Chạy trực tiếp trên local không có fixture trả `(0 rows)`; truy vấn hợp lệ. Fixture xác nhận
account mới với 100 lượt được chọn, account mới 99 lượt và account đã tạo 48 giờ không được chọn.

### `Kiểm tra EXECUTE của RPC/helper` — đạt, exit 0

```text
DO
PASS: public/private RPC grants and inaccessible helpers.
```

[Log đầy đủ](/tmp/dramaru-reco-review-grants.log)

`git diff --check` đạt. So sánh byte xác nhận migration cũ và rate limit không đổi;
script xác nhận giữ banner dự thảo và toàn bộ ghi chú `[ПРОВЕРИТЬ ЮРИСТУ…]` trong các văn bản đã sửa.

## Chưa làm / giới hạn kiểm chứng

- Không tự xóa watch_history đã được bản cũ ghi nhầm từ feed: dữ liệu cũ không có dấu nguồn
  đủ để phân biệt preview với xem thật trong player. Bản sửa ngăn phát sinh mới; không đoán
  và xóa lịch sử người xem.
- Không có đo tải đồng thời/production hoặc kiểm thử thiết bị thật. Benchmark trên local;
  device integration là Android parity và iOS reader-return, không phải toàn bộ QA thủ công feed.
- Không chạy lại riêng home_test.dart trong lượt này. Policy và cache có unit/widget test,
  luồng vào home có đi qua trong hai harness thiết bị.
- Giữ 21 analyzer info có sẵn ngoài phạm vi sửa. Kotlin/Swift Package Manager có thông báo
  từ plugin fluttertoast trong build; không làm hỏng hai integration test.
- Hai harness để bản app test trên emulator/simulator; cài lại bản app bình thường nếu tiếp tục
  sử dụng. Tài khoản test đã được xóa.
- Tài liệu pháp lý vẫn là dự thảo chờ luật sư; không đổi số phiên bản bằng tay. Không chỉnh
  rate limit, không triển khai biện pháp chống nhiều tài khoản khách ngoài truy vấn rà soát.

## File thay đổi trong lượt review

### backend

- `backend/supabase/migrations/20261102000200_reco_review_fixes.sql`
- `backend/supabase/snippets/reco-suspicious-new-accounts.sql`
- `backend/tests/recommendations.sql`
- `backend/tests/related-dramas.sql`

### app

- `app/lib/src/pages/start_gate.dart`
- `app/lib/src/service/feed_progress_policy.dart`
- `app/lib/src/service/related_drama_service.dart`
- `app/lib/src/solutions/minidrama/pages/feed.dart`
- `app/test/feed_progress_policy_test.dart`
- `app/test/genre_gate_test.dart`

### web

- `web/src/assets/js/catalog-data.js`
- `web/tests/watch.test.mjs`

### docs

- `docs/legal/ru/consent.md`
- `docs/legal/ru/recommendation-rules.md`
- `docs/prompts/personal-recommendations-fixes.md`
- `docs/recommendations-review-validation.md`
- `docs/recommendations.md`

