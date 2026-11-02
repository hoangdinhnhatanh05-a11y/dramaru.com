# Báo cáo triển khai gợi ý cá nhân hóa — 02/11/2026

Nhánh `feat/personal-recommendations`, tạo từ `main`. Chỉ Supabase local
`supabase_db_phim-ngan-ai` / 127.0.0.1:54321. Không dùng DB từ xa, không reset DB,
không push hoặc merge. Không sửa thanh toán T-Kassa/IAP.

## Commit

- `2f4b346`: lưu prompt làm mốc. Khi nhận yêu cầu “commit trước khi code”, migration đã bắt đầu
  viết nhưng chưa áp dụng; commit mốc chỉ chứa prompt, rồi mới tiếp tục triển khai.
- `f6a77c2`: backend, migration, test SQL và runner.
- `bf962e9`: hoàn thiện điểm tập đầu và chặn vị trí theo duration khi cập nhật.
- `0184067`: ưu tiên mùa tiếp theo cả khi mới có một phim tương tác, bổ sung kiểm thử.
- `2825437`: Flutter, telemetry, lựa chọn thể loại, kệ, công tắc, localization và kiểm thử.
- `78f5c31`: web, lượt xem sau 5 giây, công tắc và danh sách liên quan không cá nhân hóa.
- `e24e820`: chuẩn hóa khoảng trắng đầu/cuối tag và kiểm thử đường ghi admin.
- `0e47f01`: gắn tiến độ và tín hiệu feed với tài khoản đang xem, tránh ghi nhầm sau đổi đăng nhập.
- Commit tài liệu đi sau các commit trên, chứa báo cáo này.

## Migration

`backend/supabase/migrations/20261102000100_personal_recommendations.sql` (một file).
Thêm bốn bảng, RLS/index/quyền, mốc onboarding, loại consent mới, RPC ghi/đọc,
chuẩn hóa tags, công thức/đa dạng/fallback; sửa save_progress, record_play,
record_consent, admin_upsert_drama và get_related_dramas. Giữ get_drama_feed cũ.

Migration đầu đã chạy bằng `npx --no-install supabase migration up --local`.
Các chỉnh sửa hàm sau đó đã được áp lại bằng `CREATE OR REPLACE FUNCTION` qua docker exec
trên cùng DB local. File migration cuối chứa đầy đủ các định nghĩa đã kiểm thử.

## Kết quả thực tế

| Lệnh | Kết quả |
|---|---|
| `cd backend && npm run start` | Đạt; local stack hoạt động |
| `npx --no-install supabase migration up --local` | Đạt; applied 20261102000100 |
| `npm run test:reco` | Đạt; fixtures rollback; bao gồm cold-start, romance, lịch sử, mùa, skip, opt-out, dedup/day/cap300, tuổi, exclude/fallback, anon, RLS, giới hạn input |
| `npm run test:related` | Đạt; cập nhật test quyền anon thành bị từ chối, authenticated vẫn giữ ranking cũ |
| `npm run test:android` | Đạt sau sửa nullable và mở web8080; emulator-5554, Android parity + report admin |
| `DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer npm run test:reader-return` | Đạt trên iPhone18Pro simulator; quyền ВИП cập nhật, tập khóa phát được, không trừ coin |
| `npm run test:notifications` | Đạt; thời điểm reset, quyền, phim nháp/xóa và dọn fixtures |
| `cd app && flutter gen-l10n` | Đạt; sinh lại hai file Dart |
| `cd app && flutter test --reporter expanded` | Đạt, 54 tests; gồm 5 tests mới cho feed signals, batching/ownership/offline, 5 giây phát, chọn ≤5 genre và công tắc offline |
| `flutter analyze` trong bản sao ASCII | Lần kiểm tra nghiêm ngặt báo info; ba lỗi nullable lúc đầu đã được sửa |
| `flutter analyze --no-fatal-infos` trong bản sao ASCII | Exit 0; 0 error, 0 warning, 21 info ở code có sẵn (deprecated/style) |
| `cd web && npm test` | Đạt, 19 tests; có test mô-đun trang xem thật không gọi record_play khi vừa playing/seek, chỉ gọi sau 5 giây |
| `cd web && npm run build` | Đạt; cảnh báo tài liệu pháp lý vẫn là bản nháp như chủ đích |
| `git diff --check` | Đạt |
| Kiểm tra banner và ghi chú pháp lý bằng script | Đạt; giữ nguyên banner dự thảo và toàn bộ `[ПРОВЕРИТЬ ЮРИСТУ…]` |

EXPLAIN ANALYZE cuối trong test: thêm 1.000 phim và 10.000 episode_views cùng một user,
ngoài 11 phim fixture chức năng. Có ANALYZE các bảng trước truy vấn.

```text
get_personal_feed('{}',10)
Result ... (actual time=20.520..20.521 rows=1 loops=1)
Buffers: shared hit=1808
Planning Time: 0.003 ms
Execution Time: 20.525 ms

get_for_you(20)
Result ... (actual time=19.873..19.873 rows=1 loops=1)
Buffers: shared hit=1368
Planning Time: 0.003 ms
Execution Time: 19.876 ms
```

Đều dưới mục tiêu khoảng 50 ms trên máy local này. Các lần đo trước khoảng 20–23 ms.
Đây là benchmark local, không phải cam kết latency trên production hoặc dưới tải đồng thời.

Các lỗi thực tế đã gặp và đã khắc phục/chạy lại:

```text
SQL fixture: could not determine polymorphic type because input has type unknown
  -> thêm ::text cho array_fill trong test; test:reco đã đạt.
Android lần đầu: connect ECONNREFUSED 127.0.0.1:8080
  -> mở npm run serve; chạy lại.
Reader-return trước khi boot: AssertionError: Use a booted iOS simulator, never a real phone
  -> boot simulator được cấu hình, chạy lại đạt.
Analyzer/Android build ban đầu:
  Property 'dramaId' cannot be accessed on 'DramaMeta?' because it is potentially null.
  feed_service.dart:55 (hai chỗ), :58
  -> xử lý nullable; Android chạy lại đạt; analyzer không còn error/warning.
```

Có một vài lệnh npm/gen-l10n/format ban đầu gọi từ root thay vì thư mục con và bị lỗi đường dẫn;
đã chạy lại ở backend/app đúng thư mục. Không dùng những lần gọi đó làm bằng chứng test đạt.

## Quyết định thiết kế và giới hạn

- Thêm `previous_skip_at`: chỉ skip_count + last_skip_at không thể biết có thật hai skip trong
  14 ngày; hai mốc gần nhất giải quyết chính xác mà không cần event log.
- `get_genre_prefs` trả object gồm tags/onboarded/enabled; thêm mốc ở profiles để hỏi một lần/account,
  kể cả khi bỏ qua hoặc tắt rồi bật lại. Bỏ qua khi offline được ghi nhớ trên thiết bị.
- “Không lặp exclude” và “không rỗng khi hết ứng viên” được dung hòa: không lặp nếu vẫn còn
  phim chưa tải hợp lệ; khi hết thì server cho quay vòng. App không nối thẻ trùng vào danh sách
  hiện tại; người xem có thể refresh. Danh sách exclude trong phiên là 500 ID tải gần nhất.
- Đa dạng là ưu tiên trong nhóm lọc hiện tại: nếu không có tag chính khác hoặc phim ngoài top3,
  dùng ứng viên còn lại; không thể bảo đảm tuyệt đối trên danh mục thiếu thể loại.
- Web trước đây gọi chung get_related_dramas. Vì RPC app nay lọc đã xem và chỉ authenticated,
  web chuyển sang metadata get_drama_catalog công khai rồi xếp tag/mùa tại client để giữ
  không cá nhân hóa và vẫn phục vụ khách chưa đăng nhập. Chi phí đọc metadata tăng theo catalog.
- Tắt trên app có hiệu lực ngay ở trạng thái UI/thu thập local; server xóa dữ liệu sau khi nhận
  withdrawal. Nếu offline thì có thông báo chờ đồng bộ; không thể tải thứ tự mới khi không có mạng.
  Web dùng cách lưu/khôi phục khi lỗi giống công tắc marketing hiện có, không thêm hàng đợi web.
- Chống gian lận lượt xem ở phạm vi dedup/cap theo account, không có bằng chứng mật mã cho
  5 giây xem và không giải quyết việc tạo nhiều tài khoản khách. Client cũ có thể gọi sớm.
- Không dùng like_count, unlock/coin/payment để tính affinity; không thêm ML/embedding/hạ tầng.
- Đã chạy trên iOS simulator và Android emulator. Chưa QA thủ công toàn bộ màn mới ở mọi cỡ
  màn hình/cỡ chữ, chưa đo tải đồng thời, chưa chạy trên thiết bị thật hoặc DB production.
- `home_test.dart` và helper đã cập nhật cho tab/màn onboarding; chưa chạy riêng toàn bộ
  integration `home_test.dart` (local hiện chỉ có một phim publish, trong khi test cũ cần nhiều
  poster và hạng top). Android/reader-return integration đã chạy và vượt qua đường vào home mới.
- Hai harness integration để lại bản app kiểm thử trên simulator/emulator; cần cài lại app
  bình thường nếu tiếp tục sử dụng chúng. Tài khoản/fixture của harness đã được dọn.
- Văn bản pháp lý vẫn là dự thảo chờ luật sư. Không tự đổi số phiên bản; build tính phiên bản.

## File thay đổi

### backend

- `backend/package.json`
- `backend/supabase/migrations/20261102000100_personal_recommendations.sql`
- `backend/tests/recommendations.mjs`
- `backend/tests/recommendations.sql`
- `backend/tests/related-dramas.sql`

### app

- `app/integration_test/helpers.dart`
- `app/integration_test/home_test.dart`
- `app/lib/src/config.dart`
- `app/lib/src/localization/app_localizations.dart`
- `app/lib/src/localization/app_localizations_ru.dart`
- `app/lib/src/localization/app_ru.arb`
- `app/lib/src/pages/genre_preferences_page.dart`
- `app/lib/src/pages/home_page.dart`
- `app/lib/src/pages/profile_page.dart`
- `app/lib/src/pages/start_gate.dart`
- `app/lib/src/service/consent_service.dart`
- `app/lib/src/service/feed_signal_service.dart`
- `app/lib/src/service/playback_engagement.dart`
- `app/lib/src/solutions/minidrama/pages/drama_channel.dart`
- `app/lib/src/solutions/minidrama/pages/feed.dart`
- `app/lib/src/solutions/minidrama/service/feed_service.dart`
- `app/lib/src/solutions/minidrama/video_sdk/player_controller.dart`
- `app/lib/src/solutions/minidrama/video_sdk/video_controller.dart`
- `app/lib/src/solutions/minidrama/widgets/vertical_page/drama_leading.dart`
- `app/lib/src/solutions/minidrama/widgets/vertical_page/recommend_bar.dart`
- `app/lib/src/widgets/for_you_shelf.dart`
- `app/lib/src/widgets/recommendation_settings.dart`
- `app/test/recommendations_test.dart`

### web

- `web/src/assets/js/account.js`
- `web/src/assets/js/catalog-data.js`
- `web/src/assets/js/playback-engagement.js`
- `web/src/assets/js/watch.js`
- `web/src/pages/account.html`
- `web/tests/recommendations.test.mjs`
- `web/tests/watch.test.mjs`

### docs

- `docs/legal/ru/consent.md`
- `docs/legal/ru/privacy-policy.md`
- `docs/legal/ru/recommendation-rules.md`
- `docs/prompts/personal-recommendations.md`
- `docs/recommendations-validation.md`
- `docs/recommendations.md`

