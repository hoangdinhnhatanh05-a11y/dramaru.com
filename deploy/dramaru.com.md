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

Website công khai: <https://45.81.33.78/>. Không cần SSH hoặc tên miền.
HTTP cổng 80 chuyển sang HTTPS cổng 443. `server-web` dùng chứng chỉ IP Let's Encrypt
profile `shortlived`, Caddy tự quản lý gia hạn trong `/srv/dramaru.com/caddy-ip`.
Server `.env` đặt `COMPOSE_PROFILES=server-ip`; API của bản build dùng cùng origin IP.
Postgres và Studio vẫn chỉ truy cập nội bộ.

Build/cập nhật bản IP:

```bash
cd /Users/foc/Projects/dramaru.com/web
npm run build -- --config config.server.json
rsync -a --delete dist/ dramaru.com:/srv/dramaru.com/web-public/
```

`config.server.json` được Git bỏ qua. `SITE_URL` và `SUPABASE_URL` cùng là
`https://45.81.33.78`. Bản nội bộ qua SSH vẫn ở `web-preview` và dùng cấu hình riêng.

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

Ngày chuẩn bị, `dramaru.com` và `www.dramaru.com` còn trỏ tới `5.129.205.85`.
Chủ dự án dự định đổi DNS ngày 02/11/2026. Các bản ghi cần có:

| Tên | Loại | Giá trị |
| --- | --- | --- |
| `@` | A | `45.81.33.78` |
| `www` | A | `45.81.33.78` |
| `api` | A | `45.81.33.78` |
| `studio` | A | `45.81.33.78` |

Nếu có AAAA cũ, chỉ giữ khi IPv6 thực sự thuộc server này. Domain `video` dành cho
CDN, không tự động trỏ về VPS. Caddy công khai dùng profile `public`, chưa bật khi
DNS còn trỏ server cũ. File `Caddyfile` đã cấu hình API, Studio có Basic Auth và website.

Trước khi bật website, hoàn thiện `web/config.prod.json`, thông tin người bán và các
tài liệu pháp lý. Build release sẽ kiểm tra các mục bắt buộc; không bỏ `--release`.
Trên Mac:

```bash
cd /Users/foc/Projects/dramaru.com/web
npm ci --ignore-scripts
npm run build:release
rsync -a dist/ dramaru.com:/opt/stacks/dramaru.com/web/dist/
```

Khi chuyển sang tên miền: đặt `COMPOSE_PROFILES=public` trong `.env`, dừng
`server-web` bằng `docker compose --profile server-ip stop server-web` để nhường cổng 80/443.
Khi DNS đã đúng và bản release đã chép lên:

```bash
ssh dramaru.com
cd /opt/stacks/dramaru.com/deploy
docker compose --profile public up -d caddy
docker compose logs --tail 50 caddy
```

Caddy tự xin và gia hạn chứng chỉ. Kiểm tra `https://dramaru.com`,
`https://api.dramaru.com/auth/v1/health` (kèm anon key), và `https://studio.dramaru.com`.
Username/password Studio ở `deploy/.env`; không đưa secrets vào repo hoặc chat.

## Sao lưu và cập nhật

`dramaru.service` bật stack khi boot; các container có `restart: unless-stopped`.
`dramaru-backup.timer` sao lưu Postgres hằng ngày lúc 04:30 Europe/Moscow
(08:30 giờ Việt Nam), có độ lệch ngẫu nhiên tối đa 15 phút. File ở
`/srv/dramaru.com/backups`, giữ 7 ngày và luôn giữ ít nhất 3 bản mới nhất.
Đây là backup **trên cùng server**. Chưa có credentials Object Storage cho backup
ngoài server; cấu hình `BACKUP_S3_*` rồi bỏ `--local-only` trong service để sử dụng.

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

Nếu sửa cấu hình Caddy công khai: `docker compose --profile public up -d caddy`.
Build và chép website riêng theo hướng dẫn trên. Không chạy `docker compose down -v`,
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
