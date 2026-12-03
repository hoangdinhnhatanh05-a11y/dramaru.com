# Checklist bảo mật trước khi lên production

Hiện dramaru.com vẫn là bản demo, chưa bán thật. Danh sách này lấy từ đợt audit bảo mật chỉ-đọc ngày
06/11/2026, gồm những việc **phải xong trước khi mở bán hoặc có người dùng thật**. Mã như `SEC-1` là
mã của mục trong báo cáo audit.

Mỗi việc có một dòng **⚠ Sửa ẩu thì hỏng:** ghi lại những gì đã từng làm hỏng hoặc rất dễ làm hỏng app.
Đọc dòng đó trước khi bắt tay. Mỗi lần chỉ sửa một mục, thử trên máy hoặc DB chạy thử trước rồi mới
đưa lên server.

## A. Bắt buộc trước khi mở bán

### 1. Đổi khoá ký link video CDN (SEC-1)

Khoá hiện tại đã lộ: Codex từng in nó ra trong phiên ngày 03/11/2026, tức là khoá đã được gửi lên
server OpenAI. Khoá cũng từng nằm trong Supabase chạy thử trên máy Mac. Có khoá này thì ai cũng tự
tạo được link xem mọi tập trả phí.

Nên làm lúc vắng người (khuya giờ Moscow), vì trong vài phút đổi khoá video có thể lỗi.

- [ ] Tạo khoá mới 32 ký tự. Lệnh dưới chép khoá vào clipboard, không in ra màn hình:
  `LC_ALL=C tr -dc 'A-Za-z0-9' </dev/urandom | head -c 32 > ~/.dramaru-cdn-key-new && chmod 600 ~/.dramaru-cdn-key-new && pbcopy < ~/.dramaru-cdn-key-new`
- [ ] Yandex Cloud → Cloud CDN → **video.dramaru.com** → «Доступ по защищённому токену» → dán khoá → lưu.
- [x] ~~Làm y hệt với **video.dramaru.aadc.ru**~~: tài nguyên cũ này đã xoá ngày 11.11.2026, không còn
  gì phải đổi ở đó.
- [ ] Ngay sau đó vào https://dramaru.com/admin/ → «Секретный ключ CDN» → dán → lưu. Ô phải hiện «(ключ задан)».
- [ ] Chờ khoảng 15 phút, rồi thử 1 tập miễn phí và 1 tập VIP trên web, iOS và Android.
- [ ] Khi đã chạy tốt: thay `YC_CDN_SECURE_KEY` trong `~/.phim-video.env` bằng khoá mới, hoặc xoá dòng
  này vì không script nào đọc nó. Xoá `~/.dramaru-cdn-key-new`.
- [ ] Dọn các bản sao khoá cũ trên máy (sau khi đổi thì chúng vô hại, chỉ cho sạch):
  - 3 file log `yc_cdn_resource_*` trong `~/.config/yandex-cloud/logs/`;
  - log phiên Codex ngày 03/11 trong `~/.codex/sessions/2026/11/03/`.

⚠ Sửa ẩu thì hỏng:
- Lệch khoá giữa CDN và `/admin/`, hoặc chỉ đổi ở một trong hai tài nguyên CDN, là **mọi video lỗi 403**
  với mọi người, kể cả tập miễn phí.
- Nếu sau 15 phút vẫn lỗi, đặt lại khoá cũ ở cả 3 chỗ. Khoá cũ vẫn còn trong `~/.phim-video.env`, nên
  đừng sửa file đó trước khi chắc chắn mọi thứ chạy.
- Link đã phát ra trước lúc đổi sẽ chết ngay: người đang xem dở phải mở lại tập.

### 2. Đổi khoá upload S3 của service account video-uploader (SEC-1)

Khoá này không bị đọc lộ qua mạng, nhưng từng nằm trong `.env.local` của máy chạy thử. Lên production
thì nên thay.

- [ ] Yandex Cloud → service account `video-uploader` → tạo static key mới.
- [ ] Cập nhật khoá mới ở 3 nơi:
  - `deploy/functions.env` trên server, rồi chạy `deploy/scripts/deploy-functions.sh`;
  - `~/.config/dramaru.com/functions.env`;
  - `~/.phim-video.env`.
- [ ] Thử upload một ảnh bìa trong `/admin/`, và từ máy Mac tải lên một tập ngắn bằng `upload-videos.mjs`.
  Đừng dùng `--dry-run` cho bước này, vì chế độ đó không dùng tới khoá. Khi cả hai chạy thì xoá static
  key cũ.

⚠ Sửa ẩu thì hỏng: xoá khoá cũ trước khi server dùng khoá mới làm upload trong admin ngừng chạy. Video
đang phát không bị ảnh hưởng.

### 3. Máy Mac chạy thử không giữ bí mật thật (SEC-1)

Phần dọn máy đã làm ngày 06/11/2026: xoá `cdn_secure_token` khỏi DB chạy thử, xoá `YC_S3_*` khỏi
`backend/supabase/functions/.env.local` và `.env.active-demo`. Phần còn lại phải giữ lâu dài:

- [ ] Không chép khoá của bản thật vào DB chạy thử hay `.env.local`. Cần thử upload thì tạo bucket và
  khoá riêng cho thử nghiệm.
- [ ] Bật tường lửa macOS: System Settings → Network → Firewall. Khi macOS hỏi có cho Docker nhận kết
  nối không, chọn từ chối. Lý do: Supabase chạy thử mở cổng 54321–54324 cho cả mạng Wi-Fi, dùng khoá
  mặc định công khai, và Studio không cần mật khẩu.

⚠ Sửa ẩu thì hỏng: bật tường lửa làm điện thoại không kết nối qua Wi-Fi tới máy Mac để test app được
(`app/env/local-device.json`). Khi cần test thì tạm cho phép, xong thì tắt lại.

### 4. Thanh toán T-Kassa thật (PAY-3, DEF-5)

- [ ] Thay terminal DEMO bằng terminal thật trong `deploy/functions.env` trên server, rồi đặt
  `TKASSA_CHECKOUT_ENABLED=true`. Các bước chi tiết ở `docs/payments-tkassa.md`.
- [x] Thêm chặn trong code: server từ chối terminal DEMO khi `TKASSA_CHECKOUT_ENABLED=true` (PAY-3).
  Khi đó cấu hình nhầm sẽ không cấp được VIP/xu thật bằng thẻ test. Đã làm 03/12/2026: `tkassa-init`
  trả `CHECKOUT_PAUSED` và `deploy-functions.sh` từ chối deploy. Cùng lúc, cờ này nay **mặc định tạm
  dừng**: chỉ `true` (bán thật) hoặc `demo` (terminal DEMO) mới tạo đơn. Máy dev chạy lại
  `npm run setup:local` để thêm `TKASSA_CHECKOUT_ENABLED=demo` vào `.env.local`.
- [ ] Thanh toán thật một gói rẻ nhất. Kiểm tra xu/VIP được cộng đúng một lần và email biên nhận tới nơi.
- [ ] Ghi rõ quy trình hoàn tiền: hoàn tiền **không** tự thu hồi xu, VIP hay tập đã mở khoá, nên người
  vận hành phải xử lý tay (DEF-5).

⚠ Sửa ẩu thì hỏng: điều kiện chặn DEMO viết sai có thể làm `tkassa-init` từ chối cả đơn thật. Thử bằng
terminal thật trước khi thông báo mở bán.

### 5. Đăng nhập bằng mã email (AUTH-1, AUTH-2)

Hiện tại mã có 6 số, sống 1 giờ, và chỉ bị giới hạn số lần nhập theo từng IP. Ngoài ra, ai cũng làm cạn
được hạn mức email chung (300 thư mỗi giờ).

- [x] Code: `MAILER_OTP_EXP=600` (10 phút) trong mẫu `.env`, `docker-compose.yml`, `config.toml`; mẫu thư
  ghi «Код действует 10 минут» (03/12/2026).
- [ ] Trên server: sửa `MAILER_OTP_EXP=600` trong `deploy/.env` (file này ghi đè giá trị mặc định), rồi
  `docker compose up -d auth mail-templates`. Gửi thử một mã.
- [ ] Hạ `RATE_LIMIT_OTP` xuống thấp hơn nhiều so với `RATE_LIMIT_EMAIL_SENT`, ví dụ 5 lần mỗi 5 phút cho
  mỗi IP. Hạ `RATE_LIMIT_VERIFY` vừa phải.
- [ ] Thêm `limit_req` trong nginx cho `/auth/v1/otp`, `/auth/v1/signup`, `/auth/v1/recover`.
- [ ] Đặt cảnh báo khi dùng 50% hạn mức Postbox, và cảnh báo khi `/auth/v1/verify` sai nhiều.

⚠ Sửa ẩu thì hỏng:
- **Không** đổi mã sang 8 số khi app đã phát hành còn cố định ô nhập 6 số
  (`app/lib/src/pages/account_sheet.dart:283`), vì mọi người dùng app sẽ không đăng nhập được.
- **Không** bật captcha khi app/web chưa gửi token captcha, vì app cũ sẽ không tạo được khách và không
  đăng nhập được.
- **Không** đặt `limit_req` lên `/auth/v1/token`, vì làm mới phiên bị chặn thì người dùng bị đăng xuất
  hàng loạt.
- Giới hạn theo IP quá thấp sẽ chặn nhầm người dùng nhà mạng di động Nga, vốn đi chung một IP.

### 6. Xác thực hai bước cho admin (GAP2-3)

Trước đây admin chỉ cần mã email 6 số, nên chiếm được hộp thư admin là đổi được phim, giá, cấu hình CDN,
xóa tài khoản người dùng và bật bảo trì. Code đã xong (migration `20261112000100_admin_mfa.sql`,
`docs/admin-panel.md` mục «Đăng nhập hai bước»):

- [x] Màn hình đăng ký (mã QR) và nhập mã TOTP trong `/admin/`; admin chưa có mã được đăng ký ngay ở mức `aal1`.
- [x] `is_admin()` và `admin-upload` yêu cầu phiên mức `aal2`.
- [x] TOTP bật trong `deploy/docker-compose.yml` và `backend/supabase/config.toml`.
- [ ] Trên server, **theo thứ tự**: `git pull` → `docker compose up -d auth` (bật TOTP) → đưa function
  `admin-upload` lên → chạy migration → build lại web.
- [ ] Admin đăng ký TOTP ở lần đăng nhập `/admin/` đầu tiên sau khi cập nhật; lưu khóa dự phòng.

⚠ Chạy migration khi TOTP chưa bật trong Auth thì `/admin/` không vào được (báo cần bật TOTP) cho tới khi bật.
SQL bằng postgres vẫn dùng được.

### 7. Dữ liệu cá nhân và 152-FZ (PRV-5, AUTH-5)

- [ ] Chuyển hộp thư hỗ trợ từ Gmail sang dịch vụ đặt ở Nga trên tên miền dramaru.com (ví dụ Yandex 360).
  Sửa `SUPPORT_EMAIL` trong config web/app, chính sách, văn bản đồng ý và ghi chú App Store. Nhờ luật sư
  xác nhận việc này.
- [x] Xoá tài khoản trong app (11/11/2026): Hồ sơ → «Удалить аккаунт» gửi yêu cầu, người vận hành xoá trong
  30 ngày bằng `admin_execute_account_deletion()` (xem `docs/legal/privacy-operations.md`). Chỉ gửi email
  thì Apple 5.1.1(v) và Google Play không chấp nhận.
- [ ] Văn bản pháp lý (Политика, mục xoá dữ liệu) nên nhắc thêm nút trong app; nhờ luật sư khi sửa.
  App vẫn **không** có nút rút đồng ý.

⚠ Sửa ẩu thì hỏng:
- App đã phát hành còn trỏ về Gmail, nên giữ Gmail tự chuyển tiếp một thời gian, đừng xoá ngay.
- Sửa văn bản pháp lý là đổi phiên bản đồng ý.
- Đừng bật lại `delete_my_account()` cũ: xoá thẳng sẽ mất xu, VIP và lịch sử mua mà không khôi phục được.

### 8. Web và email hệ thống (WEB-1, WEB-5, INF-3)

- [ ] Thêm `Strict-Transport-Security "max-age=31536000" always` vào
  `deploy/nginx/snippets/dramaru-locations.conf` và khối `api.dramaru.com` trong
  `deploy/nginx/templates/dramaru-aliases.conf`. Chạy `nginx -t` rồi reload.
- [ ] Build web thật bằng `npm run build:release`, không dùng `npm run build`, để bước lưu trữ văn bản
  pháp lý và các kiểm tra https được chạy.
- [ ] Email hệ thống dùng khoá Postbox chỉ-gửi riêng cho DramaRU, không dùng chung mật khẩu ứng dụng của
  hộp thư cá nhân với dự án WB_web_bot.

⚠ Sửa ẩu thì hỏng:
- Chưa thêm `includeSubDomains` hay `preload` cho HSTS: trình duyệt nhớ một năm và không gỡ được.
- Cấu hình SMTP sai là không ai nhận được mã đăng nhập. Gửi thử một mã trước khi cắt cấu hình cũ, và nhớ
  đổi cả `GOTRUE_SMTP_*` lẫn `SMTP_*` của email-worker.

### 9. Server khớp với code

- [ ] Đẩy code mới lên remote `dramaru` (hiện chậm hơn `origin/main` 2 commit) và chạy migration trên
  server. App 1.0.2 (8) có thể cần migration `20261103000100` và `20261103000200`.
- [ ] Sửa `app/integration_test/reader_mode_test.dart`: file này còn import `single_unlock_modal.dart` đã bị xoá.

## B. Trước khi bật mua qua App Store / Google Play

Hai lỗi dưới đây hiện chưa kích hoạt vì đang dùng `PAYMENT_PROVIDER=tkassa`. **Phải sửa xong trước khi
đặt `PAYMENT_PROVIDER=iap`.**

- [ ] PAY-1: `iap-verify` đọc productId, orderId và trạng thái từ phản hồi của Google, không tin giá trị
  app gửi lên. Dùng `encodeURIComponent` cho productId/token, và bắt buộc `obfuscatedAccountId` trùng
  user id.
- [ ] DEF-3: một gói VIP chỉ cấp VIP cho chủ giao dịch gốc. «Khôi phục mua» sang tài khoản khác phải
  chuyển quyền rõ ràng.

⚠ Sửa ẩu thì hỏng: chặn cứng mọi tài khoản không phải chủ gốc làm hỏng «Khôi phục mua» hợp lệ trên máy
mới. Phải quyết định quy tắc trước khi code, và thử bằng tài khoản test của Google/Apple.

## C. Nên làm sớm sau khi ra mắt

- [ ] **EDGE-1, bucket video:** bucket video chỉ được bảo vệ bằng dải IP chung của Yandex CDN, và tên
  file tập trả phí đoán được. Cho bucket chỉ cho CDN của mình đọc (xác thực, hoặc header bí mật), và đặt
  tên file ngẫu nhiên cho video mới.
  ⚠ Chuyển bucket sang «С авторизацией» khi CDN chưa cấu hình xác thực là mọi tập lỗi
  (`docs/video-pipeline.md:49-51`). Làm thử với một tập trước.
- [ ] **DEF-1, thưởng đăng ký:** trao thưởng theo email đã chuẩn hoá (bỏ `+tag`; bỏ dấu chấm chỉ với
  gmail), hoặc trao sau hành động có giá trị.
  ⚠ Trigger nằm trên `auth.users`: lỗi trigger làm hỏng bước xác minh email, nên bắt buộc có test.
- [ ] **DEF-2, lượt xem:** `record_play` chỉ đếm tập người gọi được xem.
  ⚠ Với tập không được xem thì lặng lẽ bỏ qua, không báo lỗi, vì app sẽ hiện lỗi khi phát.
- [ ] **RLS-1, chống spam:** giới hạn theo IP cho báo lỗi tập phim và nhật ký đồng ý.
  ⚠ Không chặn hẳn khách vì app đang cho khách báo lỗi. Không bao giờ bỏ qua việc **rút** đồng ý.
- [ ] **APP-1, app bản sau:** thêm `detectSessionInUri: false` vào `FlutterAuthClientOptions`
  (`app/lib/main.dart:41`).
- [x] **GAP2-7, app bản sau:** «mở khoá tất cả / 10 tập tiếp» trên Android gọi
  `unlock_episodes_checked` với giá tối đa đã hiển thị (code 03/12/2026, có hiệu lực từ bản app kế tiếp;
  server cần migration `20261101000400_web_coin_unlock.sql`).
  ⚠ Không xoá hay đổi `unlock_episodes`, vì app cũ vẫn gọi hàm này.
- [ ] **GAP2-4, GAP2-5, admin:**
  - với phim đã có người mua, dùng «ẩn phim» thay vì xoá;
  - thêm bảng nhật ký thao tác admin, không lưu khoá CDN dạng rõ trong đó.
- [ ] **INF-1, bản sao lưu:** mã hoá bản sao lưu DB trước khi tải lên (age/gpg).
  ⚠ Mất khoá giải mã là mất mọi bản sao lưu. Sửa `restore.sh` cùng lúc và thử khôi phục thật một lần.

## D. Củng cố khi có thời gian

- [ ] **EDGE-2:** nâng độ dài tối thiểu của khoá CDN lên 24–32 ký tự trong ràng buộc và trong `admin_set_cdn_settings`.
- [ ] **EDGE-3:** upload trong admin dùng thư mục theo id phim, không theo tên rút gọn. Chỉ áp dụng cho upload mới.
- [ ] **EDGE-4:** mỗi Edge Function chỉ nhận các biến nó cần.
  ⚠ Thiếu `TKASSA_PASSWORD` thì `tkassa-notify` không xác nhận được thanh toán.
- [ ] **SEC-2:** ghim phiên bản `jose` và triển khai `deno.lock`; ghim image Supabase theo digest.
- [ ] **RLS-3:** thu hẹp quyền mặc định trên bảng, hàm và `net.http_*`.
  ⚠ **Rất dễ làm hỏng app:** trang chủ, danh mục và phát video cho khách đang chạy nhờ quyền mặc định.
  Chỉ làm trên DB thử với toàn bộ test.
- [ ] **GAP3-1:** bỏ route GraphQL không dùng. Kiểm tra `kong.yml` trước khi restart Kong.
- [ ] **RLS-2:** thay `_is_registered_user(uuid)` trong 11 chính sách bằng hàm không tham số, rồi mới thu hồi quyền.
- [ ] **PRV-2:** `record_feed_view` không ghi khi người dùng đã tắt gợi ý cá nhân.
- [ ] **PRV-3:** xoá tài khoản thì dọn luôn `auth.audit_log_entries`; dọn định kỳ tài khoản email chưa xác nhận.
  ⚠ Không xoá dữ liệu thanh toán, không xoá khách ẩn danh hay tài khoản demo.
- [ ] **PRV-6:** web báo lỗi khi ghi đồng ý thất bại; sau đó mới bắt buộc có bản ghi `pd_processing`.
- [ ] **AUTH-3:** mẫu email recovery/invite chuyển sang `otp.html` tiếng Nga; `GOTRUE_URI_ALLOW_LIST` chỉ gồm URL https.
- [ ] **WEB-2:** ô email/mã trên trang đăng nhập web không đưa email lên URL khi JavaScript chưa tải xong.
- [ ] **WEB-3:** CSP `img-src` chỉ cho `images.dramaru.com`.
  ⚠ Trước đó đếm xem `cover_url` nào đang trỏ ra ngoài.
- [ ] **GAP1-2:** trên server kiểm tra có IPv6 thật không (`dig AAAA`, `docker network inspect nginx-proxy`).
- [ ] **APP-3:** xoá 2 file `Packaging.log` trong `app/build/` vì chúng chứa token phiên Apple Developer.
- [ ] **SEC-3:** thêm `store-assets/` vào `.gitignore`; không dùng `git push --mirror`.

## E. Kiểm tra cuối trước giờ mở bán

- [ ] Đăng nhập bằng mã email trên web, iOS và Android. Mã tới trong vòng 1 phút.
- [ ] Phát được tập miễn phí và tập VIP. Tập bị khoá không có link.
- [ ] Mua thật gói rẻ nhất qua T-Kassa: xu/VIP cộng đúng một lần.
- [ ] Đăng nhập admin bằng TOTP. Đổi giá một tập rồi đổi lại.
- [ ] Bản sao lưu đêm qua có trên Object Storage, và đã thử khôi phục một lần.
- [ ] `curl -sI https://dramaru.com` có `strict-transport-security`.
