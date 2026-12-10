# Thông báo & Push (Mobile App + Web + Admin)

Trong app: **Профиль → Уведомления** (mở cho **cả khách chưa đăng nhập** và tài khoản email);
thẻ điểm danh cũng có nút **Напоминать о подарках**.

## 1. Luồng bật & 3 loại thông báo

- Sau màn đồng ý dữ liệu (consent), lần đầu vào app sẽ hiện hộp thoại 1 chạm **«Включить уведомления?»**
  **trước** hộp thoại điểm danh hằng ngày. Bấm **«Включить»** sẽ xin quyền hệ thống (iOS/Android) và
  **tự bật toàn bộ 3 loại thông báo** (trên Web Push nút **«Включить уведомления»** cũng bật sẵn cả 3 mục ngay khi đăng ký).
- Nếu người dùng đã cấp quyền thông báo trong cài đặt điện thoại mà chưa từng tự tắt công tắc nào,
  app tự bật sẵn các loại thông báo (`autoEnableIfPermitted`). Nếu đã chủ động tắt, lựa chọn được tôn trọng.
- **Khách chưa đăng nhập:** nhận được nhắc *Xem tiếp* (lưu cục bộ khi xem trên player hoặc Feed)
  và *Giới thiệu / Phim mới* (cả local lẫn remote push nếu đã cấp quyền). Khi khách đăng nhập/đăng ký
  bằng email trên cùng thiết bị, lựa chọn thông báo được giữ nguyên. Khi chuyển giữa 2 tài khoản đã đăng ký
  hoặc đăng xuất, toàn bộ lịch cũ và tùy chọn bị xóa sạch.

Ba nhóm công tắc và **4 khung giờ vàng mỗi ngày** (theo múi giờ máy, khung yên lặng **22:45–09:30**, cách nhau ≥ 2 giờ):
1. **Xem tiếp (`Продолжить просмотр`):** nhắc ngay trong ngày sau **4 giờ** kể từ lúc xem dở, tiếp theo sau
   **1, 2, 3 và 7 ngày** (bắt tiến độ từ `DramaPlayerView`, tab `Feed`, và `get_continue_watching`).
   Hiện **tên phim + số tập**; riêng **phim 18+ tự động che tên** trên màn hình khóa. Xem hết tập cuối hủy toàn bộ lịch xem tiếp.
2. **Phim mới & gợi ý (`Новинки и рекомендации` — 4 khung/ngày trên cả server push & local):**
   - **Sáng (`09:30–12:00`, local `10:15`):** ưu tiên **phim mới ra mắt** (`Премьера: … 🔥`).
   - **Nghỉ trưa (`12:00–15:30`, local `12:45`):** gợi ý phim giải trí giờ ăn trưa (`На перерыв: … ✨`).
   - **Ăn tối (`17:30–20:30`, local `18:00`):** top phim buổi tối (`Хит вечера: … 🔥`) hoặc nhắc xem tiếp.
   - **Trước khi ngủ (`20:30–22:45`, local `22:00`):** gợi ý cày phim buổi tối (`Перед сном: … 🌙`).
   - Xoay vòng phim chưa xem (không lặp trong 14 ngày; tự xoay vòng dự phòng không lặp trong 24 giờ khi kho phim ít), che tên nếu 18+, iOS & Web luôn lọc bỏ 18+. Cộng thêm các chiến dịch gửi tay từ `/admin/`.
3. **Quà hằng ngày (`Ежедневные подарки`, chỉ tài khoản đã đăng nhập):** mặc định 20:00 theo giờ máy,
   hẹn trước tối đa 14 ngày. Nhận quà trên app hủy ngay lời nhắc hôm nay. Đã bật `ENABLE_DAILY_REWARDS=true`
   trên cả `app/env/prod.json` (iOS) và `app/env/prod-android.json` (Android).
   *(Lưu ý: với bản iOS nộp App Store dạng Reader Mode, cân nhắc kiểm tra lại policy Apple nếu bật xu/quà.)*

Trên iOS, `DarwinNotificationDetails` bật `presentSound: true`, `presentBanner: true`, `presentList: true`,
`presentAlert: true` để thông báo luôn có âm thanh mặc định ở nền và hiện banner rõ ràng.

## 2. Kích hoạt Remote Push từ server (APNs + FCM)

Local notification hoạt động **ngay lập tức** không cần key. Để bật thêm Remote Push gửi từ server
(kể cả khi người dùng không mở app > 14 ngày) và gửi chiến dịch từ **`/admin/` → Push-уведомления**:

### Bước 1: Chạy migration SQL
Áp dụng `backend/supabase/migrations/20261204000200_mobile_push_notifications.sql` trên database.

### Bước 2: Cấu hình iOS (Apple APNs)
1. Trong Apple Developer Portal → **Certificates, Identifiers & Profiles → Identifiers → `com.dramaru.app`**:
   bật capability **Push Notifications** (`app/ios/Runner/Runner.entitlements` đã có `aps-environment`).
2. Vào **Keys → +** → tạo khóa có bật **Apple Push Notifications service (APNs)** → tải file `.p8`
   và ghi lại **Key ID** (`APNS_KEY_ID`) + **Team ID** (`APNS_TEAM_ID`).
3. Không cần thêm SDK bên thứ ba; `AppDelegate.swift` đăng ký native qua channel `dramaru/push_token`
   và worker ký JWT ES256 gọi thẳng APNs HTTP/2 (`api.push.apple.com` / `api.sandbox.push.apple.com`).

### Bước 3: Cấu hình Android (Firebase FCM HTTP v1)
1. Tạo project trên Firebase Console → thêm app Android với package `com.dramaru.app` → tải
   **`google-services.json`** đặt vào **`app/android/app/google-services.json`** (không commit nếu private).
   Gradle trong `app/android/app/build.gradle.kts` sẽ **tự động** bật plugin Google Services và source set
   `src/fcm/kotlin` khi phát hiện file này (không có file vẫn build bình thường bằng `src/nofcm/kotlin`).
2. Trong Firebase Console → **Project Settings → Service Accounts → Generate new private key** → tải file JSON
   (lấy `project_id`, `client_email`, `private_key` hoặc mount file read-only vào container `push-worker`).

### Bước 4: Bật trong `deploy/.env` và build lại `push-worker`
Điền các biến mới (xem `deploy/.env.example`):
```env
MOBILE_PUSH_ENABLED=true
APNS_KEY_ID=...
APNS_TEAM_ID=...
APNS_BUNDLE_ID=com.dramaru.app
APNS_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"
# hoặc APNS_PRIVATE_KEY_FILE=/run/secrets/apns.p8

FCM_PROJECT_ID=...
FCM_CLIENT_EMAIL=...
FCM_PRIVATE_KEY="-----BEGIN PRIVATE KEY-----\n...\n-----END PRIVATE KEY-----"
# hoặc FCM_SERVICE_ACCOUNT_FILE=/run/secrets/fcm-sa.json
```
Sau đó rebuild & restart `push-worker`:
```bash
cd deploy
docker compose up -d --build push-worker
```
*(Nếu mới cấu hình 1 trong 2 nền tảng iOS hoặc Android, worker chỉ claim job của nền tảng đã có key.
Từ 04/12/2026 trên `dramaru.com`: đã bật `MOBILE_PUSH_ENABLED=true` cho cả **iOS APNs** và **Android FCM HTTP v1**
(`dramaru-2efd2`), đã xác thực kết nối JWT/OAuth2 bằng token giả; cần kiểm tra thêm gửi thực tế lên thiết bị thật.)*

### Bước 5: Lưu ý pháp lý 152-ФЗ (Nga)
Đã cập nhật `docs/legal/ru/privacy-policy.md` (bản cũ vẫn lưu ở `docs/legal/archive/privacy/051c71fafc17.md`).
Vì APNs (Apple) và FCM (Google) là hạ tầng nước ngoài, trước khi bật `MOBILE_PUSH_ENABLED=true` cho người dùng
Nga, cần rebuild website để xuất bản bản Chính sách bảo mật mới và hoàn tất thông báo chuyển dữ liệu xuyên
biên giới theo điều 12 luật 152-ФЗ với Roskomnadzor (xem `docs/legal/README.md`).

## 3. Gửi thông báo giới thiệu phim từ `/admin/`

Mở `/admin/` (đăng nhập + mã 2FA authenticator) → tab **Push-уведомления**:
- Xem số lượng thiết bị iPhone / Android / Web đã đăng ký.
- Chọn phim (tự điền tiêu đề & nội dung tiếng Nga gợi ý), chọn đối tượng (`all`/`ios`/`android`/`web`),
  xem trước đúng nội dung màn hình khóa và gửi ngay (hoặc hủy khi đang ở trạng thái `в очереди`).
- Phim **18+** tự động loại bỏ thiết bị iPhone & trình duyệt web, chỉ gửi Android đã bật 18+ với nội dung
  màn hình khóa trung tính (không lộ tên phim).

## 4. Kiểm tra

```bash
cd app && flutter gen-l10n && flutter test test && dart analyze lib test
cd ../deploy/push && npm test
cd ../../web && npm test
```
SQL tests (chạy trong transaction `ROLLBACK` trên DB đã apply migrations):
- `backend/tests/browser-notifications.sql`
- `backend/tests/mobile-push.sql`
