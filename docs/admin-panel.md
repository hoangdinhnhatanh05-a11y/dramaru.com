# Trang quản trị /admin/: thêm phim và tải video lên Yandex Cloud từ trình duyệt

Trang này dành cho chủ app: mở `https://<tên miền>/admin/` (máy mình: `http://127.0.0.1:8080/admin/`),
đăng nhập bằng **login + mật khẩu** quản trị (tạo bằng `deploy/scripts/admin-user.sh`) rồi:

- **Dashboard** (tiếng Việt, mở mặc định): tổng quan KPI (thời lượng xem, người xem, lượt phát, DAU/WAU/MAU, VIP, doanh thu T-Kassa/IAP, độ trễ API P95), báo cáo hiệu quả bộ phim & drill-down từng tập (phễu giữ chân vs tập 1, đánh dấu paywall, xuất CSV), performance & latency hệ thống (Live Probe qua edge function `admin-health`, histogram P50/P95/P99 theo giờ, thống kê PostgreSQL, `pg_stat_statements`, độ trễ hàng đợi email/push), và cảnh báo vận hành.
- **Сериалы**: thêm / sửa / xóa phim (tên, mô tả, poster, hướng video, số tập miễn phí, giá xu, tag, banner, ẩn-hiện).
- **Серии**: thêm tập — chọn file video trên máy, trang tự tải lên bucket `dramaru-video` với thanh tiến độ,
  tự đo thời lượng, tự chụp ảnh bìa từ giây thứ 1 và tải lên bucket `dramaru-covers`. Có thể nhập link
  `.mp4`/`.m3u8` công khai thay cho file. Tập đã có thì tải lại = ghi đè.
- **Настройки видео**: điền `cdn_base_url`, khóa bí mật CDN và thời hạn link (bước 4 của docs/video-pipeline.md)
  mà không cần vào Supabase Studio. Khóa chỉ báo «задан/не задан», giá trị không bao giờ hiện ra.
- **Приложение**: nhắc cập nhật, bắt buộc cập nhật và chế độ bảo trì cho app iOS/Android
  (chi tiết: [docs/app-config.md](app-config.md)).
- **Удаление аккаунтов**: yêu cầu xóa tài khoản gửi từ app; xóa hoặc hủy yêu cầu (mục cuối file này).

Phim đăng (`Опубликован`) hiện ngay trong app và trên web; khán giả nhận link CDN đã ký như mô tả trong
docs/video-pipeline.md — server chỉ ký link cho tập đã mở khóa.

## Đăng nhập bằng login + mật khẩu (migration `20261210000300_admin_password_login.sql`)

Từ 10/12/2026 chủ app chọn đăng nhập `/admin/` chỉ bằng **login + mật khẩu**, bỏ bước mã từ ứng dụng
xác thực (trước đó: email + mã 6 số + TOTP, migration `20261112000100_admin_mfa.sql`). Hệ quả cần biết:
ai có mật khẩu là có toàn quyền trang quản trị (catalog, xóa tài khoản, bảo trì, push, doanh thu).
Dùng mật khẩu dài, ngẫu nhiên, lưu trong trình quản lý mật khẩu, không gửi qua chat.

- Login `admin` ứng với địa chỉ nội bộ `admin@admin.dramaru.com` trong Auth. Không cần hộp thư, không
  thư nào được gửi tới đó. Trang tự ghép (`web/src/assets/js/admin-login.js`); gõ cả địa chỉ email
  cũng được.
- Mật khẩu chỉ được giữ cho tài khoản có `app_metadata.admin_password = true` (do script đặt) hoặc
  tài khoản demo; mọi tài khoản khác vẫn bị trigger `only_demo_passwords` xóa mật khẩu.
- `is_admin()`, `admin-upload`, `admin-health` chỉ còn kiểm tra bảng `admin_users`, không xét `aal`.

### Tạo / đổi mật khẩu / thu hồi (trên server)

```bash
ssh dramaru.com
cd /opt/stacks/dramaru.com/deploy
scripts/admin-user.sh admin            # hỏi mật khẩu 2 lần (không hiện); tạo mới hoặc đặt mật khẩu mới
scripts/admin-user.sh admin --remove   # thu hồi quyền quản trị
```

Quên mật khẩu: chạy lại lệnh đầu để đặt mật khẩu mới.

### Admin cũ đăng nhập bằng email

`backend/scripts/add-admin.mjs` (`npm run add:admin -- --email ...`) vẫn cấp quyền cho một tài khoản
email, nhưng trang `/admin/` giờ chỉ có ô login + mật khẩu: tài khoản email không có mật khẩu thì vào
`/admin/` bằng cách đăng nhập ở `/login/` trước (mã 6 số), rồi mở `/admin/`.

## Chuẩn bị upload (làm một lần)

Trang tải video thẳng từ trình duyệt lên Object Storage bằng link PUT đã ký (SigV4) do edge function
`admin-upload` tạo — file không đi qua server web, khóa S3 không bao giờ tới trình duyệt.

1. Bucket `dramaru-video` (riêng tư) và `dramaru-covers` (công khai) như docs/video-pipeline.md bước 1–3.
2. **Bật CORS cho cả 2 bucket** để trình duyệt PUT thẳng được (mặc định Yandex tắt, trình duyệt sẽ nhận
   lỗi mạng khi tải file). Một lần bằng yc CLI (đã làm 25-10-2026 cho dramaru-video/dramaru-covers):
   `yc storage bucket update --name <bucket> --cors "allowed-origins=*,allowed-methods=METHOD_PUT,allowed-headers=*,max-age-seconds=3600"`.
   `*` là an toàn vì request không mang credential — chữ ký trong link presign mới là chìa khóa; muốn chặt
   hơn thì thay `*` bằng tên miền site.
3. Khóa tĩnh của tài khoản `video-uploader` (đã có trong `~/.phim-video.env`) điền vào
   `deploy/functions.env` (mẫu: `deploy/functions.env.example`, khối `Yandex Object Storage`):

   ```
   YC_BUCKET=dramaru-video
   YC_S3_KEY_ID=<Идентификатор ключа>
   YC_S3_SECRET=<Секретный ключ>
   YC_COVERS_BUCKET=dramaru-covers
   ```

   Trên máy chủ chạy lại `deploy/scripts/deploy-functions.sh`. Máy mình: **không** chép khóa của bucket
   thật vào `backend/supabase/functions/.env.local`, vì Supabase chạy thử mở cổng cho cả mạng Wi-Fi và
   dùng khóa mặc định công khai. Muốn thử tải lên trên máy thì tạo bucket và khóa riêng cho thử nghiệm,
   ghi vào `.env.local`, rồi chạy `npm run functions` trong `backend/`. Khóa ký CDN (`cdn_secure_token`)
   của bản thật cũng không đưa vào DB chạy thử.
3. Trong `web/config.json` thêm nguồn upload để CSP cho phép trình duyệt PUT thẳng:

   ```json
   "UPLOAD_ORIGINS": ["https://storage.yandexcloud.net"]
   ```

   rồi build lại web (`node build.mjs`). Mặc định đã có trong `config.example.json`.

Chưa điền khóa thì trang vẫn sửa được dữ liệu, chỉ mục tải file báo «Хранилище видео не настроено».

## Lưu ý khi tải video

- **MP4 (H.264) phát tốt nhất** trong app; chấp nhận cả .mov / .webm / .mkv nhưng một số máy Android
  có thể không phát. Tối đa 5 GB / file (giới hạn của S3 single PUT).
- Nên nén sẵn theo chuẩn của `npm run videos:prepare` (720x1280, CRF 23, faststart) — trang quản trị
  **không chuyển đổi** định dạng. Có thể dùng `videos:prepare` trước rồi tải file đã nén qua trang.
- Tập miễn phí phát ngay cả khi chưa cài CDN (rơi về `video_url` nếu có). Muốn phát từ bucket phải làm
  bước 4 của docs/video-pipeline.md (CDN + khóa), điền khóa ở tab «Настройки видео».
- **Thay nội dung tập đã có**: khán giả có thể còn nhận bản cũ từ bộ nhớ đệm CDN tới 30 ngày. Chạy
  `yc cdn cache purge --resource-id <id_CDN> --path /videos/<tên-phim>/ep-NNN.mp4` sau khi ghi đè.
- Xóa phim/tập chỉ xóa dòng trong database; file trên bucket vẫn còn (tài khoản upload không có quyền xóa),
  dọn bằng console Yandex khi cần.

## Kiểm tra nhanh trên máy mình

```bash
cd backend && npm run functions          # admin-upload + các hàm khác, env đã có sẵn
cd ../web && node build.mjs && node serve.mjs 8080   # nếu chưa chạy
# tạo admin local: PHIM_ENV_FILE=<file có SERVICE_ROLE_KEY=... và KONG_HTTP_PORT=54321> \
#   DB_CONTAINER=supabase_db_phim-ngan-ai bash deploy/scripts/admin-user.sh admin
# mở http://127.0.0.1:8080/admin/ — đăng nhập bằng login + mật khẩu vừa đặt
```

## Cấu trúc (cho người sửa code)

- Migration `backend/supabase/migrations/20261025000200_admin_panel.sql`: bảng `admin_users`,
  hàm `is_admin()` và các RPC `admin_*` (mọi hàm kiểm tra is_admin trước khi chạy; người thường nhận FORBIDDEN).
- Edge function `backend/supabase/functions/admin-upload/`: kiểm JWT + admin, sinh đường dẫn
  `videos/<slug-tên-phim>/ep-NNN.<ext>` (slug theo scripts/upload-videos.mjs, giữ nguyên thư mục của phim),
  ký link PUT bằng `_shared/s3-presign.ts` (SigV4 tự viết — chuẩn đã đối chiếu ký với aws-sdk và PUT thử
  lên bucket thật). Ảnh bìa/poster trả thêm `publicUrl` công khai.
- Đăng nhập login + mật khẩu: migration `20261210000300_admin_password_login.sql` (`is_admin()` chỉ xét
  `admin_users`, trigger giữ mật khẩu cho `app_metadata.admin_password`), `web/src/assets/js/admin-login.js`
  (`signInWithPassword`, rồi `admin_session()` để báo tài khoản không phải admin), script
  `deploy/scripts/admin-user.sh`. Kiểm tra: `backend/tests/admin-access.sql`, `web/tests/admin.test.mjs`.
- Trang: `web/src/pages/admin.html` + `web/src/assets/js/admin.js` (tiến độ qua XHR, ảnh bìa vẽ từ
  `<video>` lên canvas), không dùng innerHTML, dữ liệu chỉ qua `textContent` như các trang khác.
  Tab **Dashboard**: `web/src/assets/js/admin-dashboard.js` (biểu đồ SVG thuần, tuân thủ CSP `style-src 'self'`),
  telemetry web nhẹ `web/src/assets/js/telemetry.js` (không lưu PII, tự tắt trên `/admin/`),
  edge function live probe `backend/supabase/functions/admin-health/` + `_shared/telemetry.ts`,
  migration `backend/supabase/migrations/20261207000100_admin_dashboard.sql` (`system_metric_hourly`
  histogram 16 bucket, `episode_daily_stats` + backfill từ `episode_views`, 4 RPC `admin_dashboard_*`
  đòi `is_admin()`). Kiểm tra: `backend/tests/admin-dashboard.sql` và `web/tests/dashboard.test.mjs`.
  Tab «Приложение» và «Удаление аккаунтов»: `admin-app-config.js`, `admin-deletions.js`, RPC trong
  migration `20261111000300_admin_app_ops.sql`. Kiểm tra: `backend/tests/admin-app-ops.sql` và
  `web/tests/admin.test.mjs`.

## Báo lỗi tập phim

Tab **«Сообщения о проблемах»** nhận báo lỗi từ nút cờ trên app iOS/Android.
Mỗi mục có tên phim, số tập, vị trí đang xem, loại lỗi, mô tả, thời gian, nền tảng và tài khoản gửi.
Các loại lỗi: video không chạy, âm thanh, phụ đề, sai tập, vấn đề khác (cần mô tả).

- Lọc theo **Новые / В работе / Решённые / Все**; mỗi trang 20 mục.
- Chọn trạng thái **Новое → В работе → Решено**, thêm ghi chú cho đội xử lý rồi bấm **Сохранить**.
- Link **Открыть серию** mở đúng phim/tập để kiểm tra.
- Chỉ tài khoản có quyền admin đọc/cập nhật được. Người xem chỉ gửi báo lỗi cho tập đã công bố;
  không đọc được danh sách báo lỗi hay ghi chú nội bộ.
- Mô tả/ghi chú tối đa 1000 ký tự, tối đa 10 báo lỗi/giờ/tài khoản. Gửi lại cùng tập, loại lỗi và
  nội dung trong 5 phút trả về cùng báo lỗi, giúp tránh trùng khi mạng chập chờn.
- Không thu link video có chữ ký, token đăng nhập hoặc ảnh màn hình. Nội dung báo lỗi là thông tin
  hỗ trợ riêng tư. Xóa tập không xóa báo lỗi: tên phim/số tập được giữ để xử lý lịch sử.

Migration: `20261026000200_episode_reports.sql`. Kiểm tra trên Supabase local bằng
`cd backend && npm run test:episode-reports`; bài kiểm tra tự dọn dữ liệu thử do nó tạo.

## Yêu cầu xóa tài khoản

Tab **«Удаление аккаунтов»** liệt kê yêu cầu gửi từ «Профиль» → «Удалить аккаунт» trong app
(migration `20261111000100_account_deletion_requests.sql`). Người dùng được hứa xóa **trong 30 ngày**
và được hủy yêu cầu trong app cho tới lúc xóa.

- Lọc **Ждут удаления / Удалены / Отменены / Все**; yêu cầu đang chờ xếp theo hạn gần nhất trước,
  còn ≤ 3 ngày hoặc quá hạn thì hiện màu đỏ.
- **Удалить аккаунт навсегда**: phải gõ lại email của tài khoản; server cũng kiểm tra email
  (`admin_process_account_deletion`), nên bấm nhầm dòng không xóa được. Việc xóa không hoàn tác được:
  xóa tài khoản, xu, ВИП, lịch sử, yêu thích, đăng ký thông báo; đơn thanh toán và nhật ký đồng ý
  giữ lại không gắn với tài khoản; lưu số xu, hạn ВИП và tổng tiền đã trả để xử lý khiếu nại.
- Nên xóa gần tới hạn: trong lúc chờ, chủ tài khoản còn hủy được (ví dụ khi yêu cầu do người khác
  gửi từ máy bị mất). Không để quá hạn.
- Tài khoản demo cho App Review và tài khoản admin không xóa được (`DEMO_ACCOUNT`, `ADMIN_ACCOUNT`):
  với demo, bấm **Отменить запрос**. Hủy cũng dùng khi chủ tài khoản rút yêu cầu qua email.
- Server ghi admin nào đã xóa/hủy (`processed_by`, `canceled_by`). Quy trình đầy đủ và cách xử lý
  bằng SQL khi không vào được trang: [docs/legal/privacy-operations.md](legal/privacy-operations.md).
