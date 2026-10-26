# Scan vòng 2 — Dart app + SQL/RLS + Edge Functions (phần Semgrep không với tới)

Ngày: 2026-10-25 · Phương pháp: review thủ công có truy vết data flow (fp-check discipline).
Lý do vòng 2: Semgrep không hỗ trợ Dart, không đánh giá được RLS/business-logic SQL và logic Edge Functions.

**Kết luận: 1 finding TRUNG BÌNH, 3 finding THẤP, 0 finding NGHIÊM TRỌNG. Kiến trúc bảo mật phần tiền/giá/xu được thiết kế đúng nguyên tắc "không bao giờ tin client".**

> **Trạng thái sửa: cả 4 finding đã sửa ngày 2026-10-25** — xem `backend/supabase/migrations/20261025000100_security_hardening.sql` (R2-2/3/4) và các thay đổi trong `app/` (R2-1: `pubspec.yaml`, `lib/src/service/secure_session_storage.dart` mới, `lib/main.dart`, `android/app/src/main/AndroidManifest.xml`).
> Đã kiểm chứng: migration áp dụng sạch qua `supabase db reset`; `has_function_privilege('anon', record_play) = false`, authenticated = true; add_comment chặn lần 11/giờ với TOO_MANY_REQUESTS; search 5000 ký tự trả 200 trong ~10ms; `dart analyze` không có lỗi mới (1 deprecation `anonKey` có sẵn từ supabase_flutter 2.18, không liên quan); `npm run build` web thành công.

---

## Findings

### R2-1 [TRUNG BÌNH] Session token (kèm refresh token sống dài) lưu plaintext trong SharedPreferences + Android cho phép backup dữ liệu app

- **Vị trí**: `app/lib/main.dart:35` — `Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey)` không truyền `authOptions.localStorage`.
- **Cơ chế**: `supabase_flutter` 2.18.3 (pubspec.lock) mặc định dùng `SharedPreferencesLocalStorage` (xác nhận trong source package: `supabase.dart:137-144`). Trên Android đó là file XML không mã hóa trong `/data/data/<pkg>/shared_prefs`; iOS là NSUserDefaults plist.
- **Cộng hưởng**: `android/app/src/main/AndroidManifest.xml` thẻ `<application>` không đặt `android:allowBackup` → mặc định **true** → SharedPreferences nằm trong auto-backup (Google) và có thể bị extract qua backup trên thiết bị cũ/mở khóa bootloader.
- **Tác động**: refresh token = truy cập tài khoản vô thời hạn (ví xu, VIP, lịch sử xem, khả năng xóa tài khoản). Điều kiện khai thác: truy cập file backup hoặc thiết bị đã root — không khai thác được từ xa, nên mức TRUNG BÌNH (OWASP MASVS-STORE-1 / MASTG-STORAGE).
- **Sửa** (làm sau, không vội):
  1. `Supabase.initialize(..., authOptions: AuthOptions(localStorage: SupabaseLocalStorage()))` với `flutter_secure_storage` (Android Keystore / iOS Keychain);
  2. `android:allowBackup="false"` (hoặc `fullBackupContent`/`dataExtractionRules` loại trừ shared_prefs).

### R2-2 [THẤP] `record_play(uuid)` để EXECUTE cho cả anon, không auth, không rate-limit

- **Vị trí**: `backend/supabase/migrations/20261023000000_init.sql:367-372` — không có dòng revoke nào ở mọi migration (đã grep toàn bộ `migrations/`).
- **Kịch bản**: ai có anon key (công khai trong app/web) gọi `POST /rest/v1/rpc/record_play` vòng lặp với mọi episode_id → inflate `play_count` tùy ý → lệch bảng "Популярное/Топ" (đặt hàng theo play_count), tăng tải ghi DB.
- **Tác động**: chỉ thống kê/thứ tự hiển thị — không đụng tiền hay dữ liệu cá nhân.
- **Sửa**: `revoke execute on function public.record_play(uuid) from public, anon; grant ... to authenticated;` (app luôn có session, kể cả guest).

### R2-3 [THẤP] `add_comment` không giới hạn tần suất → spam bình luận

- **Vị trí**: `init.sql:351-364`. Có kiểm độ dài (CHECK 1–500, btrim) và auth, nhưng không rate-limit như `record_consent` (20/giờ).
- **Sửa**: thêm advisory lock + đếm như consents; README đã ghi "báo cáo/ẩn bình luận xấu" là việc chưa làm — xác nhận đúng.

### R2-4 [THẤP/INFO] `search_dramas` không giới hạn độ dài query

- **Vị trí**: `store_vip_engagement.sql:339-348`. `%`/`_` trong input người dùng hoạt động như wildcard LIKE (chỉ làm rộng kết quả, không phải SQL injection — chuỗi nối vào pattern, không vào SQL text); query không chặn trên độ dài → quét rộng. `max_rows=1000` (config.toml) chặn kích thước response.
- **Sửa**: `left(p_query, 100)` khi build pattern.

---

## Đã kiểm tra — sạch (kèm căn cứ)

### Edge Functions (tiền)
- **tkassa-init** (`functions/tkassa-init/index.ts`): JWT bắt buộc + `admin.auth.getUser` (194-196); giá do `create_payment_order()` tính từ bảng, app chỉ gửi `productId` (91); RPC chạy đúng JWT người dùng nên `auth.uid()` quyết định ownership; checkPayment lọc `eq('user_id', userId)` (169) — không IDOR; GetState đối chiếu `state.OrderId === orderId` trước khi áp (175); `devAutoconfirm` từ chối chạy cạnh terminal thật (84-86).
- **tkassa-notify** (`functions/tkassa-notify/index.ts`): webhook verify Token SHA-256 theo mật khẩu terminal, so sánh constant-time (`_shared/tkassa.ts:86-93`), kiểm TerminalKey riêng (55); không bao giờ `grant` ngoài `confirm_payment_order`.
- **iap-verify**: không tin dữ liệu app — hỏi lại Apple/Google (server-to-server); `grant_purchase` idempotent theo `unique(platform, transaction_id)`; gói xu chỉ cộng khi `appAccountToken === userId` (chống nhận xu hộ người khác, 183-185); `IAP_ALLOW_UNVERIFIED` chỉ dùng dev.

### SQL / RLS (17 migration)
- RLS bật trên **mọi** bảng; `episodes` cố ý **không** có policy SELECT → `video_url`/`video_path` tập khóa không lộ qua PostgREST; đọc qua `get_drama_list()` kiểm free/VIP/unlock từng tập.
- `confirm_payment_order` (`20261024000200_tkassa_payments.sql:198-265`): `select ... for update` chống đua notification; idempotent (paid → `granted:false`); **kiểm số tiền khớp** (`AMOUNT_MISMATCH`), PaymentId khớp (`PAYMENT_MISMATCH`) → lệch thì `review`, không bao giờ tự cộng; revoke khỏi public/anon/authenticated, chỉ service_role.
- `grant_purchase`: unique + `on conflict do nothing`; xu chỉ cộng khi giao dịch MỚI; VIP dùng `greatest(vip_until, ...)`.
- `unlock_episodes`: khóa dòng ví `for update`, giá server tính lại, check đủ xu, VIP không trừ.
- `app_settings` (chứa `cdn_secure_token` BÍ MẬT): RLS bật, **không có** policy nào cho app + policy restrictive chặn vĩnh viễn `cdn_secure_token` kể cả khi sau này thêm policy đọc khác (`20261024000100_cdn_signed_urls.sql:56-59`).
- `video_path` có CHECK constraint chặn traversal (`.`/`..`/`//`/ký tự lạ).
- `create_payment_order`: chặn tài khoản guest, yêu cầu email đã xác nhận (hóa đơn 54-ФЗ), giới hạn 10 đơn/10 phút.
- `password_demo_only.sql`: bản vá chủ động cho tấn công chiếm tài khoản (đăng ký trước email nạn nhân kèm mật khẩu) — trigger xóa mọi mật khẩu không phải tài khoản demo.
- Consents: validate type/source/version bằng enum + regex, rate-limit 20/giờ với advisory lock; rút lại đồng ý không bao giờ bị rate-limit (đúng 152-ФЗ).
- seed.sql: không chứa mật khẩu/key.

### Dart app
- `config.dart`: chỉ anon key qua dart-define (mặc định rỗng) — không có service_role/secret nào trong app; grep toàn `lib/` không thấy `service_role|sb_secret`.
- `constants/api.dart`: chỉ tên RPC, không còn API key VideoOne (BytePlus) cũ.
- Thanh toán (`store_service.dart:220-337`): URL do server trả, mở bằng Custom Tabs/SFSafariViewController (`launchUrl(inAppBrowserView)` — không phải WebView với JS truy cập app), polling qua RPC, client không tự cộng xu/VIP.
- Không có: `http://` ngoài `127.0.0.1` mặc định dev, `badCertificate`, WebView, clipboard dữ liệu nhạy cảm, log token.
- `shared_preferences` chỉ dùng cho cờ đồng ý/xác nhận tuổi (boolean) — không phải token (token do supabase_flutter quản, xem finding R2-1).

### Hạ tầng
- `kong.yml`: đã bỏ consumer DASHBOARD/basic-auth, bỏ route Storage/Realtime/pg-meta; admin API không expose qua Caddy (chỉ api/studio/site như Caddyfile đã review vòng 1).
- `backend/.gitignore` che `supabase/.temp/`, `supabase/functions/.env*` — sẵn sàng cho khi khởi tạo git; `functions/.env.local` chỉ chứa giá trị giả để chạy thử (đã kiểm tra tên biến, deploy script từ chối cờ dev).

## Ghi chú (không phải finding)
- Cổng 18+ là tự khai tuổi (đã được tài liệu hóa trong migration cho 436-ФЗ) — đúng cách hiểu luật của chủ app, không phải lỗ hổng kỹ thuật.
- `STUDIO_ALLOW_IPS` mặc định `0.0.0.0/0` (đã nêu vòng 1) — nhớ đặt CIDR thật khi lên production.
