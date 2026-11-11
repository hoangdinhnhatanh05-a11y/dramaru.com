# Đợt tiếp theo: sửa nốt lỗi app trước bản 1.0.3

Viết ngày 11.11.2026, sau audit toàn dự án và 4 đợt sửa trong cùng ngày. Đọc hết file này trước khi làm.

## 1. Bối cảnh

- Dự án DramaRU: app Flutter (iOS + Android) trong `app/`, Supabase tự host trong `backend/`, web trong
  `web/`, triển khai trong `deploy/`. Người xem ở Nga, giao diện tiếng Nga. Đọc `README.md` trước.
- Đường dẫn repo có dấu cách và chữ Unicode: `"/Volumes/MSI/phim ngắn AI"`, nhớ để trong dấu nháy.
- `main` ở máy, `origin` (phim-ngan-ai) và `dramaru` (dramaru.com, server pull từ đây) đều ở `dcd758a`.
- **Server production chưa pull.** Hai migration `20261111000100_account_deletion_requests.sql` và
  `20261111000200_app_config.sql` chưa chạy trên production. Chủ dự án tự làm theo `deploy/dramaru.com.md`.
- Các thay đổi chưa commit **không phải của đợt này**, không được đụng tới: `deploy/dramaru.com.md`,
  `deploy/website-preview.md`, một đoạn về aadc.ru trong `docs/pre-launch-security.md`, thư mục `store-assets/`.

### Đã xong hôm nay, đừng làm lại

| Commit | Nội dung |
| --- | --- |
| `a525f80` | Hồ sơ → «Удалить аккаунт» gửi yêu cầu xoá (RPC `request_account_deletion`), người vận hành xoá bằng `admin_execute_account_deletion`; đồng bộ ví 30 giây |
| `4def734` | iPhone không có phim 18+ (`adultContentAvailable` trong `app/lib/src/config.dart`), App Store giữ 16+ |
| `88b9a67` | `get_app_config`: ép cập nhật, nhắc cập nhật, bảo trì từ `app_settings` (`docs/app-config.md`); kênh native `dramaru/app_info` |
| `dcd758a` | Keychain lỗi không làm treo app, màn «Не удалось запустить приложение», timeout request (15 s / 30 s), wakelock theo phát thật, «Повторить» ở Рекомендации, `CoverImage`, `ru.lproj`, trang «Лицензии открытого ПО» |

Báo cáo audit đầy đủ (tiếng Việt, 158 phát hiện, có bằng chứng file:dòng):
`/private/tmp/claude-501/-Volumes-MSI-phim-ng-n-AI/810d1bb5-7a82-4005-bf9c-37fdded4f3cb/scratchpad/report/danh-gia-du-an-2026-11-11.md`
(thư mục tạm, có thể đã bị xoá; nếu còn thì đọc các mục APP-*, IOS-*, AND-*, TEST-*).

## 2. Việc của đợt này (làm theo thứ tự, mỗi việc kèm test)

### 2.1 Đăng nhập từ tập bị khoá đẩy người xem về trang chủ (APP-7)
- Hiện tại: trong trình phát, tập bị khoá hiện `VipOnlyNotice` (iOS, `app/lib/src/widgets/vip_only_notice.dart`)
  hoặc `CoinUnlockNotice` (Android). Người xem bấm «Войти», nhập mã email. Đổi tài khoản làm
  `account.identity` đổi, và `_StartGateState._onIdentityChanged` (`app/lib/src/pages/start_gate.dart`)
  gọi `popUntil(isFirst)`, nên trình phát đóng và người xem về trang chủ, mất tập đang xem.
- Cần: sau khi đăng nhập **bắt đầu từ trình phát**, người xem ở lại đúng phim và đúng tập. Quyền xem (ВИП/xu)
  được tải lại cho tài khoản mới, rồi tập mở nếu có quyền.
- Ràng buộc: lý do pop là để bỏ player, cache và tiến độ của người xem cũ. Không được để tiến độ, tín hiệu
  gợi ý hay quyền mở tập của tài khoản cũ dính sang tài khoản mới (xem `ProgressQueue` epoch, `_walletRequest`,
  `feed_progress_policy`). Gợi ý: một cờ "đổi tài khoản từ trình phát" để StartGate dựng lại các tab ở dưới
  nhưng giữ route trình phát, và trình phát tự `loadDramaList()` lại cho tài khoản mới. Đổi tài khoản từ
  Hồ sơ vẫn pop như cũ.
- Test: widget test cho luồng (giả lập đổi identity khi trình phát đang mở) + kiểm tra tiến độ không ghi
  nhầm tài khoản.

### 2.2 Form mã OTP bị bàn phím che (APP-11)
- `app/lib/src/pages/account_sheet.dart`: trên màn nhỏ (iPhone SE 375×667) hoặc cỡ chữ lớn, nút bị bàn phím che
  và không cuộn được.
- Cần: nội dung cuộn được, có padding `MediaQuery.viewInsets.bottom`, nút luôn với tới được.
- Test: widget test với `Size(375, 667)`, `textScaler: TextScaler.linear(1.5)` và bàn phím
  (`viewInsets`), bấm được nút gửi mã.

### 2.3 Link video hết hạn sau 6 giờ (APP-12)
- Link CDN có chữ ký sống `cdn_link_ttl_seconds` = 21600 s. Mở lại app sau nhiều giờ thì mọi tập và mọi mục
  feed báo lỗi, người xem phải bấm thử lại từng cái. `VideoController._retry` (`video_controller.dart`) đã có
  `refreshVideo`, nhưng chỉ chạy khi người xem bấm.
- Cần: khi phát lỗi, tự làm mới link **một lần** rồi phát lại. Khi app quay lại sau lâu (ví dụ quá 5 giờ kể
  từ lúc tải), tải lại danh sách tập (`drama_service.loadDramaList`) hoặc link feed trước khi phát.
- Test: unit test cho VideoController với link "hết hạn" (player giả báo lỗi lần đầu), chỉ refresh một lần,
  không lặp vô hạn.

### 2.4 iOS: chuỗi «тестовой версии» trong bản phát hành (IOS-11)
- `app/ios/Runner/Info.plist` có `NSLocalNetworkUsageDescription` («Подключение к серверу тестовой версии…»)
  và `NSAppTransportSecurity.NSAllowsLocalNetworking`, nên cả bản App Store cũng mang chúng.
- Cần: bỏ cả hai khỏi cấu hình **Release**, giữ cho Debug/Profile (thử trên máy thật với backend trong mạng LAN,
  `env/local-device.json`). Gợi ý: Run Script build phase dùng `/usr/libexec/PlistBuddy -c "Delete …"` trên
  `$TARGET_BUILD_DIR/$INFOPLIST_PATH` khi `$CONFIGURATION` = Release. Trước khi sửa, kiểm tra
  `app/tool/build-server-test.sh`: bản simulator build bằng cấu hình nào.
- Kiểm tra: build `--release --no-codesign` hoặc archive, rồi `plutil -p` Info.plist trong `.app`: không còn
  hai khoá. Bản debug vẫn còn.

### 2.5 Màn khởi động trắng (IOS-14, AND-11 phần splash)
- iOS `app/ios/Runner/Base.lproj/LaunchScreen.storyboard` trắng; Android `res/drawable/launch_background.xml`
  và `values*/styles.xml` trắng, trong khi app nền tối. Trên mạng chậm, màn trắng đứng 8–16 s.
- Cần: nền đen (`#000000` hoặc màu nền app trong `app/lib/src/theme.dart`), có thể thêm logo nhỏ ở giữa; Android 12+
  dùng `android:windowSplashScreenBackground`. Không cần icon mới (icon thật do chủ dự án cung cấp sau).
- Kiểm tra: build iOS simulator thành công; Android không build được trên máy này (xem mục 4).

### 2.6 Integration test và test backend cũ đang hỏng (TEST-2, TEST-3, TEST-10)
- `app/integration_test/reader_mode_test.dart` import file đã xoá `single_unlock_modal.dart`: đây là 2 lỗi
  `flutter analyze` còn lại. `store_account_test.dart`, `consent_test.dart` và `screenshots_walkthrough.dart`
  vẫn chờ các nút cũ «Удалить аккаунт навсегда», «Отозвать согласие», `accountSheetTitleSave`. Sửa theo
  luồng hiện tại (xoá tài khoản giờ là gửi yêu cầu; khách không có VIP/xu).
- Backend: `backend/tests/payment-emails.sql`, `related-dramas.sql`, `recommendations.sql`,
  `notification-reminders.mjs` lỗi `ACCOUNT_REQUIRED`, vì fixture tạo khách hoặc user chưa xác minh email.
  Fixture phải tạo user đã đăng ký (`email`, `email_confirmed_at = now()`, `is_anonymous = false`).
- Kiểm tra: `flutter analyze` không còn lỗi; các file SQL qua trên DB local (BEGIN/ROLLBACK). Integration test
  chỉ cần biên dịch được; chạy trên simulator nếu backend local có dữ liệu video (local đang không có khoá CDN,
  nên phần phát video có thể không chạy được, khi đó ghi rõ).

### 2.7 (Chỉ khi chủ dự án đồng ý) Android quay về app sau khi trả tiền (AND-8)
- Chỉ cần khi bật bán trên Android (`ENABLE_PURCHASES` trong `env/prod-android.json` đang false).
- Hiện tại: `tkassa-init` (`backend/supabase/functions/tkassa-init/index.ts`) dùng chung `TKASSA_SUCCESS_URL`.
  Trong Custom Tab, trang `/pay/success/` bắt đăng nhập web và không có nút quay về app.
- Hướng: app gửi `returnTo: "app"`, function dùng URL riêng `/pay/app-done/?order=…` (trang không cần đăng nhập,
  chỉ báo «Оплата принята, вернитесь в приложение»), có App Link `https://dramaru.com/app/return` (intent-filter
  `autoVerify` + `/.well-known/assetlinks.json`, cần SHA-256 chứng chỉ ký **của chủ dự án**). Phải sửa cả
  function, web và Android, và phải deploy function. Hỏi trước khi bắt đầu.

### 2.8 Báo crash: chưa làm, phải hỏi chủ dự án trước
- Hai lựa chọn: AppMetrica (Yandex, dữ liệu ở Nga) hoặc GlitchTip/Sentry tự host trên VPS. Phải khởi tạo
  **sau** màn đồng ý, không gửi email, lọc query `md5`/`expires` của link video. Nếu dịch vụ ở ngoài Nga
  thì đó là chuyển dữ liệu ra nước ngoài (152-ФЗ điều 12). Không tự chọn.

## 3. Quy tắc bắt buộc

- **Bảo mật trước hết** (tiền thật, dữ liệu cá nhân người Nga). Mỗi thay đổi: không lộ bí mật, không mở quyền
  RLS/RPC thừa, giới hạn tần suất khi cần. Nói ngắn gọn đã thêm bảo vệ gì và còn hở gì.
- **Không SSH vào server production**, không gửi request thay đổi trạng thái tới `dramaru.com`/`api.dramaru.com`/T-Bank.
  Không in giá trị khoá, token, mật khẩu (kể cả trong `~/.config/dramaru.com/.env`, `app/env/*.json`).
- Chữ hiển thị bằng **tiếng Nga**, theo 168-ФЗ: «ВИП» thay cho «VIP», «почта» thay cho «email». Sửa
  `app/lib/src/localization/app_ru.arb` rồi chạy `flutter gen-l10n`; file sinh ra cũng được commit.
- **iOS là app reader** (Guideline 3.1.3(a)): bản iOS không có giá, xu, nút hay link mua, chữ «купить/оплатить».
  Phim 18+ không bao giờ hiện trên iOS (`adultContentAvailable`). Màn bảo trì/cập nhật nằm phía trên Navigator:
  không dùng `Tooltip`/`showDialog` trong `AppConfigGate`.
- Thay đổi DB chỉ qua migration mới trong `backend/supabase/migrations/` (tên `2026MMDD000N00_*.sql`), kèm test SQL
  trong `backend/tests/` chạy trong BEGIN/ROLLBACK.
- Git: làm trên **nhánh riêng**, commit có dòng `Co-Authored-By`. **Không push, không merge** cho tới khi chủ dự án
  bảo. Khi được bảo: fast-forward `main` rồi push lên **cả** `origin` và `dramaru`.

## 4. Lưu ý về máy Mac này

- Mọi lệnh `flutter`/`xcodebuild`: thêm `DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer`.
- `flutter analyze` bị lỗi với đường dẫn Unicode: rsync `app/` (bỏ `ios/Pods`, `android/.gradle`, `build`,
  `.dart_tool`) vào thư mục tạm rồi analyze ở đó. `flutter test` chạy tại chỗ được.
- Supabase local: `cd backend && npm run start`. DB container `supabase_db_phim-ngan-ai`; chạy migration mới bằng
  `npx supabase migration up --local`. Test SQL:
  `docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 -c 'begin' -f - -c 'rollback' < tests/<file>.sql`.
- Web: `cd web && npm test` (cần cờ `--experimental-vm-modules`, script đã có).
- **Android không build được trên máy này**: Gradle không kết nối được Maven Central (lỗi bắt tay TLS, có thể
  do VPN). Sửa Kotlin thì phải đọc lại thật kỹ và ghi rõ là chưa biên dịch.
- Simulator: iPhone 18 Pro `8D45126A-1179-481A-81DF-0E44C1ABF187`. Ảnh chụp `xcrun simctl io booted screenshot`
  phải lưu vào thư mục tạm rồi mới copy.

## 5. Mốc kiểm tra hiện tại (phải giữ hoặc tốt hơn)

- `flutter test`: 131/131 qua.
- `flutter analyze`: 29 issues, trong đó 2 error cũ ở `reader_mode_test.dart` (mục 2.6 xoá hai lỗi này).
- SQL qua: `account-deletion.sql`, `adult-hidden-by-default.sql`, `app-config.sql`, `registered-accounts.sql`,
  `playback-coins.sql`, `browser-notifications.sql`.
- Web `npm test`: 53/53. Deno `tests/tkassa.test.ts`: 13/13.

## 6. Kết thúc đợt

- Báo cáo bằng tiếng Việt: từng mục đã làm / chưa làm, test đã chạy (số liệu thật), cái gì chưa kiểm tra được.
- Đề xuất số phiên bản tiếp theo nhưng **không tự đổi**: App Store Connect đã có 1.0.0 (1), (2) và 1.0.2 (8).
  Trong `app/build` có IPA 1.0.3 (9) build từ code chưa commit, Play đã dùng versionCode 8. Nên dùng
  `1.0.3+10`; hỏi chủ dự án.
- Nhắc chủ dự án các việc chỉ họ làm được: cập nhật server; ẩn phim demo, tải phim thật có giấy phép;
  closed test 12 người trên Play; Postbox + SPF/DKIM/DMARC; uptime check; «магазин» T-Kassa riêng;
  thông tin ИП và thủ tục Roskomnadzor; thử trên iPhone thật và iPad.
