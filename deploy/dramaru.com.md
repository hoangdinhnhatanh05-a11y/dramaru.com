# Server dramaru.com

Môi trường được chuẩn bị ngày 01/11/2026 trên `45.81.33.78`, Ubuntu 26.04 LTS,
8 vCPU, 16 GB RAM. Mã nguồn: <https://github.com/hoangdinhnhatanh05-a11y/dramaru.com> (private).

| Thành phần | Vị trí |
| --- | --- |
| Mã nguồn trên server | `/opt/stacks/dramaru.com` |
| Docker Compose | `/opt/stacks/dramaru.com/deploy` |
| Database, functions, preview, chứng chỉ, backup | `/srv/dramaru.com` |
| Secrets | `deploy/.env`, `deploy/functions.env`, quyền `600`, được Git bỏ qua |
| Bản sao secrets trên máy Mac | `/Users/foc/.config/dramaru.com/` (quyền thư mục `700`, file `600`) |
| Bản làm việc trên Mac | `/Users/foc/Projects/dramaru.com` |

Server có deploy key GitHub chỉ được **đọc** repo này. Private key nằm ở
`/root/.ssh/dramaru_github_ed25519`; không có token GitHub trên server.
Remote dùng alias SSH `github-dramaru.com`, host key lấy từ GitHub API.
Repo gốc `phim-ngan-ai` được giữ nguyên.

## Dịch vụ và truy cập

Website chính: <https://dramaru.com/>. API của web, iOS và Android:
<https://api.dramaru.com>. `www.dramaru.com` chuyển về tên miền chính.
Nginx nằm tại `/opt/stacks/nginx`, quản lý bằng Docker Compose riêng.
`COMPOSE_PROFILES` của stack DramaRU để trống; các profile Caddy `public`/`server-ip`
chỉ giữ để tham khảo/khôi phục, không bật cùng Nginx. Studio vẫn chỉ truy cập qua SSH.
Hướng dẫn vận hành và gia hạn HTTPS: [Nginx stack](nginx/README.md).

Build/cập nhật bản tên miền:

```bash
cd /Users/foc/Projects/dramaru.com/web
npm run build -- --config config.prod.json
rsync -a --delete dist/ dramaru.com:/srv/dramaru.com/web-domain/
cd ..
node app/tool/sync-server-config.mjs
```

`config.prod.json` và `config.server.json` đều dùng tên miền, được Git bỏ qua.
Bản IP đã triển khai trước đó được giữ riêng tại `/srv/dramaru.com/web-public`
để truy cập trong lúc đổi DNS; không chép build dùng API tên miền vào thư mục này
khi DNS chưa sẵn sàng. Preview qua SSH vẫn dùng cấu hình localhost riêng.

```bash
ssh dramaru.com
cd /opt/stacks/dramaru.com/deploy
docker compose ps
systemctl status dramaru.service
```

Stack mặc định chạy Postgres, Auth, REST, Kong, Studio, Meta, Edge Functions,
mẫu email, worker xác nhận thanh toán và Caddy preview. Postgres dùng `shared_buffers=2GB`,
`effective_cache_size=8GB`. Các image giữ phiên bản cố định của dự án.

Chỉ SSH `22`, HTTP `80`, HTTPS `443/tcp` và HTTP/3 `443/udp` được UFW cho phép từ ngoài.
Postgres `5432`, Kong `8000`, Studio `3000`, preview `8080` chỉ bind `127.0.0.1`.
Docker có thể bỏ qua UFW với published ports; giới hạn bind này là bắt buộc.

Xem thử từ Mac:

```bash
ssh -N -L 8080:127.0.0.1:8080 -L 3000:127.0.0.1:3000 dramaru.com
```

Mở <http://127.0.0.1:8080> (website) hoặc <http://127.0.0.1:3000> (Studio).
Website preview gọi API qua cùng tunnel; không cần đổi DNS hay file hosts.
Nội dung pháp lý được giữ nguyên theo yêu cầu chủ dự án. Danh mục dùng dữ liệu
đã nhập của chủ dự án; xem thêm `website-preview.md`.

## DNS và HTTPS

Các bản ghi DNS cần trỏ về server này:

| Tên | Loại | Giá trị |
| --- | --- | --- |
| `@` | A | `45.81.33.78` |
| `www` | A | `45.81.33.78` |
| `api` | A | `45.81.33.78` |

Nếu có AAAA cũ, chỉ giữ khi IPv6 thực sự thuộc server này. Bản ghi video trỏ tới
Yandex Cloud CDN, không trỏ sang VPS (cả hai đều **DNS only**, không bật proxy Cloudflare):

| Tên | Loại | Giá trị |
| --- | --- | --- |
| `video` | CNAME | `a4042adef7ad4039.topology.gslb.yccdn.ru` |
| `_acme-challenge.video` | CNAME | `fpqsobsvv0098229sf45.cm.yandexcloud.net` (Let's Encrypt tự gia hạn, đừng xoá) |

### CDN video

Từ 02.11.2026 server ký link cho `https://video.dramaru.com` (app_settings `cdn_base_url`).

| Tài nguyên Cloud CDN | Tên miền | Ghi chú |
| --- | --- | --- |
| `bc8rftww7avp4bh6lqnw` | `video.dramaru.com` | đang dùng; chứng chỉ Certificate Manager `fpqsobsvv0098229sf45` |

Tài nguyên cũ `bc8rrlygesdlchjkxamh` (`video.dramaru.aadc.ru`) đã xoá ngày 11.11.2026: từ 03.11 nó
chỉ còn nhận 403/307, website đang chạy cũng chỉ cho phép `video.dramaru.com`. Việc còn lại:
xoá 2 bản ghi CNAME `video.dramaru` và `_acme-challenge.video.dramaru` của `aadc.ru` trên
Cloudflare, và chứng chỉ không còn dùng `fpq01igonlpu69tv3it8` trong Certificate Manager.

Tài nguyên dùng bucket `dramaru-video`, khoá «Доступ по защищённому токену» (`cdn_secure_token`),
bỏ qua query khi cache, chia đoạn file lớn, cache 30 ngày, Host
`dramaru-video.storage.yandexcloud.net`. Đổi khoá thì đổi ở tài nguyên và ở `cdn_secure_token`
cùng lúc. Chính sách bucket `AllowCloudCDNOnly` liệt kê dải IP của Cloud CDN: cập nhật mỗi tháng
theo `docs/video-pipeline.md` mục 3.

`VIDEO_ORIGINS` của website (CSP `media-src`/`connect-src`) chỉ gồm `https://video.dramaru.com`.

**Tiền CDN.** Mỗi tài nguyên Cloud CDN trả trước gói 150 ₽/tháng (gồm 150 GB và 100 triệu request,
tính riêng từng tài nguyên). Gói bị trừ đủ ngay ngày tạo, rồi ngày 1 mỗi tháng; xoá không được
hoàn. Vượt gói: 1,054 ₽/GB. Vì vậy không tạo tài nguyên CDN để thử, và không bật «Выгрузка логов»
(5 490 ₽/tháng) hay «Экранирование источников» (3 843 ₽/tháng). Xem lượng tải: tab «Мониторинг»
của tài nguyên CDN, hoặc Billing → «Детализация», hoặc
`yc billing consumption-core get-sku-usage-report --billing-account-id dn2yqw3unuhnih22d6ir --start-date <ngày>T00:00:00Z --end-date <ngày>T23:59:59Z --aggregation-period day`
(dòng `cdn.yc.bytes.sent.prepaid` là số GB).

Nginx phục vụ website, API, chuyển hướng www và địa chỉ IP dự phòng.
Certbot quản lý một chứng chỉ SAN cho cả ba tên miền và chứng chỉ IP ngắn hạn riêng.
`nginx-certbot-renew.timer` kiểm tra mỗi 4 giờ, kiểm tra chứng chỉ/cấu hình rồi reload.

```bash
cd /opt/stacks/nginx
docker compose ps
docker compose exec nginx nginx -t
docker compose exec nginx nginx -s reload
systemctl list-timers nginx-certbot-renew.timer
```

Nginx và Kong nối qua Docker network `nginx-proxy`, alias backend `dramaru-kong`.
Cổng 8000/3000/5432 vẫn chỉ bind loopback. Nginx ghi đè các header IP người gọi để
Auth không nhận IP giả do client gửi lên. Không đổi JWT/VAPID khi chuyển proxy.
Phiên đăng nhập và quyền Web Push thuộc origin của trình duyệt: người xem cần đăng
nhập và bật thông báo lại khi chuyển từ IP sang tên miền.
Văn bản pháp lý nguồn được giữ nguyên; chỉ dùng build `--release` khi thông tin
người bán và văn bản đã hoàn thiện.

### Phim lồng tiếng (media-sync)

Từ 02.12.2026, phim lồng tiếng trong `dramaru-video/drive/xiaohongshu/out/` tự lên app.
`dramaru-media-sync.timer` chạy 15 phút một lần: `docker compose --profile tools run --rm media-sync`.
App phát qua HLS: `app_settings.hls_base_url = "https://api.dramaru.com/functions/v1/hls"`.
Khoá S3 của media-sync nằm ở `deploy/sync.env` (600, chép từ máy chủ dự án).
Trước khi bật, database được sao lưu ở `/srv/dramaru.com/backups/pre-multilang-20261202.dump`.
4 phim mẫu («Mẹ vợ và con dâu», «ДЕМО 01–03») đã được gỡ. File của chúng vẫn còn ở
`videos/me-vo-va-con-dau/` trong bucket.
Chi tiết: [media-sync/README.md](media-sync/README.md).

### CDN ảnh bìa

Ảnh bìa dùng `https://images.dramaru.com`, lấy từ bucket công khai
`dramaru-covers` qua HTTPS. Cloudflare chỉ quản lý DNS, không bật proxy cho bản ghi này.

| Cấu hình | Giá trị |
| --- | --- |
| CDN resource | `bc8r4v6dzlfwjvr5w4gh` |
| Origin group | `7831293282270334` (`s3-dramaru-covers`) |
| Host nguồn | `dramaru-covers.storage.yandexcloud.net` |
| CNAME `images` | `a4042adef7ad4039.topology.gslb.yccdn.ru` |
| Certificate Manager | `fpqf052uocn52313je6q` |
| CNAME `_acme-challenge.images` | `fpqf052uocn52313je6q.cm.yandexcloud.net` |
| Cache | Theo nguồn; mặc định 86400 giây, browser cache 86400 giây |
| Query nằm trong cache key | `v` |

`deploy/functions.env` đặt `YC_COVERS_BASE_URL=https://images.dramaru.com` cho
trang quản trị. Script tải từ Mac dùng cùng biến trong `~/.phim-video.env`.
Ảnh tải từ admin có `?v=<UUID>`; script CLI dùng MD5 của ảnh để đổi phiên bản khi nội
dung thay đổi. Vì CDN giữ `v` trong cache key, thay poster không phải chờ cache cũ hết hạn.

Migration `20261103000200_image_cdn.sql` đổi các link ảnh của bucket này trong
`dramas` và `episodes`. Trigger cũng đổi link nguồn được dán/nhập sau này; URL của
host khác và query phiên bản được giữ nguyên. Video vẫn dùng CDN có chữ ký riêng.

Trước khi áp migration/cập nhật URL, kiểm tra chứng chỉ thật tại hostname mới,
HTTP 200, ảnh khớp nguồn và phản hồi cache `HIT`; trạng thái `READY` ở control plane
chưa đảm bảo cấu hình đã đến mọi máy chủ CDN. Không tắt kiểm tra TLS để thử app.

```bash
yc cdn resource get bc8r4v6dzlfwjvr5w4gh
yc certificate-manager certificate get fpqf052uocn52313je6q --full
curl -I https://images.dramaru.com/covers/me-vo-va-con-dau/ep-001.jpg
```

## Sao lưu và cập nhật

`dramaru.service` bật backend khi boot, `nginx-stack.service` bật proxy; các container có `restart: unless-stopped`.
`dramaru-backup.timer` sao lưu Postgres hằng ngày lúc 04:30 Europe/Moscow
(08:30 giờ Việt Nam), có độ lệch ngẫu nhiên tối đa 15 phút. File ở
`/srv/dramaru.com/backups`, giữ 7 ngày và luôn giữ ít nhất 3 bản mới nhất, đồng thời
tải lên Yandex Object Storage (từ 02.11.2026). Tải lên lỗi thì service báo `failed`.

Sao lưu ngoài server (Yandex Cloud, cloud `b1g9co6rppm90j9vip3t`):

| Thành phần | Giá trị |
| --- | --- |
| Folder riêng | `dramaru-backups` (`b1g4ejgcitrfbdstj1gi`), chỉ chứa bucket sao lưu |
| Bucket | `dramaru-backups`, riêng tư, versioning bật, tối đa 20 GB, thư mục `postgres/` |
| Lifecycle | xoá bản sau 30 ngày; phiên bản cũ (bị ghi đè) giữ thêm 30 ngày; dọn delete marker |
| Service account | `dramaru-backup` (`ajem5e4kni7e612boj70`): `storage.uploader` **chỉ trên folder sao lưu** |
| Bucket policy | `dramaru-backup` chỉ `s3:PutObject` vào `postgres/*`; tài khoản chủ toàn quyền |
| Server `.env` | `BACKUP_S3_BUCKET/PREFIX/ENDPOINT/REGION`, khoá tĩnh `BACKUP_S3_ACCESS_KEY_ID/SECRET_ACCESS_KEY`, `BACKUP_REMOTE_KEEP_DAYS=0` |

Khoá trên server **chỉ ghi**: không đọc, không liệt kê, không xoá được bản sao lưu và không ghi được
vào bucket video/ảnh bìa (đã kiểm tra 02.11.2026). Server bị chiếm cũng không xoá được bản sao lưu;
bản cũ do lifecycle xoá, không phải script (`BACKUP_REMOTE_KEEP_DAYS=0`).

Vì vậy `scripts/restore.sh latest` / `s3://...` không tải được bằng khoá này. Khôi phục từ bucket:
chủ tài khoản tải file bằng `yc` trên máy của mình rồi chép lên server.

```bash
yc storage s3api list-objects --bucket dramaru-backups --prefix postgres/
yc storage s3api get-object --bucket dramaru-backups --key postgres/<tên>.dump <tên>.dump
yc storage s3api get-object --bucket dramaru-backups --key postgres/<tên>.dump.sha256 <tên>.dump.sha256
shasum -a 256 -c <tên>.dump.sha256
scp <tên>.dump <tên>.dump.sha256 dramaru.com:/srv/dramaru.com/backups/
# trên server: deploy/scripts/restore.sh --check /srv/dramaru.com/backups/<tên>.dump
```

Bản sao lưu chứa dữ liệu cá nhân (152-ФЗ): chỉ tải về khi cần khôi phục, xoá bản tải về sau khi xong.
Đổi khoá: tạo khoá mới cho `dramaru-backup`, ghi vào `.env`, chạy thử, rồi xoá khoá cũ
(`yc iam access-key list --service-account-name dramaru-backup`).

```bash
systemctl list-timers dramaru-backup.timer
systemctl start dramaru-backup.service
journalctl -u dramaru-backup.service -n 30 --no-pager
```

Cập nhật sau khi code đã được push lên repo:

```bash
cd /opt/stacks/dramaru.com
deploy/scripts/backup.sh --local-only --tag before-update
git pull --ff-only
cd deploy
docker compose pull
docker compose up -d
scripts/apply-migrations.sh
scripts/deploy-functions.sh
docker compose ps
```

Nếu sửa proxy công khai: `cd /opt/stacks/nginx` rồi kiểm tra `nginx -t` và reload theo hướng dẫn trên.
Build và chép website tên miền vào `web-domain` theo hướng dẫn trên. Không chạy `docker compose down -v`,
không sinh lại JWT/password khi database đã có dữ liệu. Khôi phục: xem
`scripts/restore.sh --help` và `deploy/README.md`.

## Những thông tin cần bổ sung để vận hành công khai

- SMTP đã cấu hình từ hộp thư Yandex của WB; [chi tiết email đăng nhập và xác nhận thanh toán](email.md).
- T-Kassa: terminal/password, cấu hình hóa đơn và chứng chỉ CA trong `functions.env`.
  Các cờ tự xác nhận thanh toán dành cho dev đều tắt.
- Kho video/CDN: `YC_*`, bucket ảnh bìa và địa chỉ CDN thật. `video.dramaru.com`
  trong cấu hình build mới là địa chỉ dự kiến.
- Website: thông tin người bán/liên hệ và hoàn thiện tài liệu pháp lý để build release.
- Backup ngoài server: credentials và bucket `BACKUP_S3_*`.

Các mục này không ngăn backend và bản preview qua SSH khởi động. Chúng chưa được
kiểm thử như một dịch vụ thanh toán, gửi email hay phát video đang vận hành thật.

## Kiểm tra đã thực hiện

- Build website preview và toàn bộ 17 kiểm thử web có sẵn đều đạt.
- Áp đủ 25 migration; website, Auth health và truy vấn REST trả HTTP 200.
- Cả 10 dịch vụ đang chạy; 9 dịch vụ có healthcheck đều healthy. Studio profile trả HTTP 200.
- `dramaru.service` đã khởi động thành công và được enable cùng Docker và backup timer.
- Đăng ký khách, JWT và trigger tạo hồ sơ hoạt động; đã xóa tài khoản thử sau kiểm tra.
- Các Edge Functions được bảo vệ trả 401 khi thiếu JWT; webhook vẫn yêu cầu xác thực riêng của T-Kassa.
- Preview không chứa password database, JWT secret, service-role key hoặc password Studio.
- Caddy preview/public và systemd units đã được kiểm tra cấu hình.
- Backup sau khi thêm email thành công, có 17 bảng public; script xác minh mục lục dump và lưu SHA-256.
- Bind Docker và luật NAT chỉ công bố cổng nội bộ trên `127.0.0.1`; thử giao thức từ Mac
  không nhận được phản hồi dịch vụ ở các cổng 5432, 8000, 3000, 8080 trên IP công khai.

Script `deploy-functions.sh` đã được sửa để chờ container healthy sau restart và
báo lỗi nếu endpoint chưa sẵn sàng. Phản hồi 401/403 (cần token), 405 (chỉ nhận POST)
được phân biệt với lỗi kết nối/404/5xx khi kiểm tra bằng OPTIONS không có token.

## Hồ sơ và Web Push

Bản Hồ sơ bổ sung ví xu, điểm danh và lịch sử xu bằng API đang dùng cho app.
Migration `20261101000200_browser_notifications.sql` thêm đăng ký theo trình duyệt
và hàng đợi gửi riêng tư. Chạy theo thứ tự:

```bash
cd /opt/stacks/dramaru.com/deploy
scripts/backup.sh --local-only --tag before-web-push
scripts/apply-migrations.sh
docker compose build push-worker
python3 scripts/configure-web-push.py
docker compose up -d --no-deps --wait push-worker
```

Script cấu hình chỉ sinh VAPID nếu chưa có, giữ nguyên khóa ở những lần chạy sau,
lưu `WEB_PUSH_*` trong `.env` quyền 600 và chỉ in **public key**. Sao lưu lại `.env`
vào kho secrets hiện có; mất hoặc đổi private key khiến đăng ký cũ không dùng được.
Không đưa private key vào Git hoặc website. Đặt public key vào `WEB_PUSH_PUBLIC_KEY`
của cấu hình web tên miền, bật `WEB_PUSH_ENABLED`, `ENABLE_COIN_WALLET`,
`ENABLE_DAILY_REWARDS`, rồi build/chép bản tên miền theo phần đầu tài liệu.

`push-worker` không mở cổng, chạy không phải root, đọc hàng đợi qua API nội bộ mỗi
30 giây. Chỉ gửi tới dịch vụ push của trình duyệt được cho phép. Job có thời hạn,
chống trùng, khóa nhận và thử lại khi lỗi mạng/429/5xx; endpoint trả 404/410 được xóa.
Đã nhận thưởng hoặc xem tiếp thì nhắc cũ bị hủy. Mỗi tài khoản có tối đa 10 trình
duyệt; nút gửi thử tối đa một lần/phút/trình duyệt. Xóa tài khoản xóa đăng ký và hàng đợi.

```bash
docker compose ps push-worker
docker compose logs --tail 30 push-worker
```

Các kiểm thử server nằm ở `backend/tests/browser-notifications.sql`; chỉ chạy cùng
migration trong transaction thử và `ROLLBACK`, không gửi thông báo thật. Kiểm thử
worker: `npm ci --prefix deploy/push --ignore-scripts` rồi `npm test --prefix deploy/push`.
Phần thông báo cần người dùng bật quyền trong trình duyệt hỗ trợ Web Push; trình
xem web tích hợp có thể không hỗ trợ. Văn bản pháp lý được giữ nguyên theo yêu cầu.

## Đồng bộ tiến độ và mở tập bằng xu

Áp migration `20261101000300_offline_progress.sql` và
`20261101000400_web_coin_unlock.sql` trước khi đưa app/web mới vào sử dụng.
`save_progress_at` giữ thời điểm xem thực tế để một bản ghi offline đến muộn không
đè lên tiến độ mới hơn. `get_drama_progress` bổ sung `updated_at`, tương thích app cũ.

Web hiển thị xác nhận giá/số dư trước khi mở một tập hoặc toàn bộ các tập còn khóa.
`unlock_episodes_checked` giới hạn chi phí theo giá đã xác nhận, dùng cùng ví và
sổ cái với app; yêu cầu lặp lại không trừ xu lần thứ hai. Luồng này độc lập với
checkout ngân hàng đang tắt. Bộ kiểm tra SQL `backend/tests/playback-coins.sql`
chạy trong transaction rollback với tài khoản tạm.

Sau khi đổi địa chỉ API của website, chạy `node app/tool/sync-server-config.mjs`
trên Mac để cập nhật cấu hình mobile, rồi build lại app. Các file cấu hình thực tế
không commit vào Git; script chỉ sao chép khóa công khai và URL.
