# Triển khai Phim Ngắn AI lên Yandex Cloud (Supabase tự host)

**VPS dramaru.com (`45.81.33.78`):** dùng [hướng dẫn riêng](dramaru.com.md).
Website chính: `https://dramaru.com`, API: `https://api.dramaru.com`.
Máy chủ này dùng [Nginx riêng tại `/opt/stacks/nginx`](nginx/README.md), Certbot tự gia hạn HTTPS.
Không bật các profile Caddy `public`/`server-ip` cùng Nginx vì dùng chung cổng 80/443.

Thư mục `deploy/` dựng toàn bộ backend của app trên **một máy ảo Ubuntu 24.04 ở Yandex Compute Cloud**
(dữ liệu người dùng nằm ở Nga theo 152-FZ; không dùng supabase.co):

```
Internet ──443/80──► Caddy (HTTPS tự động)
                      ├─ api.<tên miền>    ──► Kong ──► Auth (ẩn danh + mã email) ──► SMTP Postbox
                      │                             ├─► REST (PostgREST) ──► Postgres
                      │                             └─► Edge Functions (tkassa-*, iap-verify)
                      └─ studio.<tên miền> ──► Studio (trang quản trị, có mật khẩu)
Chỉ trên VM (127.0.0.1, vào bằng SSH tunnel): Postgres :5432, Kong :8000, Studio :3000
Sao lưu hằng ngày ──► Yandex Object Storage (bucket riêng tư)
```

| File | Dùng để |
| --- | --- |
| `docker-compose.yml` | Các dịch vụ: db, auth, rest, kong, meta, studio, functions, caddy, mail-templates |
| `.env.example` | Mọi biến cấu hình, có chú thích. `scripts/generate-keys.sh` tạo `.env` từ file này |
| `functions.env.example` | Secrets của Edge Functions (T-Kassa...) → `functions.env` |
| `Caddyfile` | HTTPS, tách `api.` và `studio.`, mật khẩu + giới hạn IP cho Studio |
| `volumes/api/` | Cấu hình Kong (bản chính thức, bỏ các route không dùng) |
| `volumes/db/` | SQL khởi tạo Postgres của Supabase (chạy một lần khi database còn trống) |
| `volumes/functions/main/` | Bộ định tuyến Edge Functions (bản chính thức + `verify_jwt` từng hàm) |
| `scripts/generate-keys.sh` | Sinh mật khẩu, JWT, khoá; tạo `.env` |
| `scripts/apply-migrations.sh` | Áp `backend/supabase/migrations/*.sql`, chạy lại nhiều lần vẫn an toàn |
| `scripts/deploy-functions.sh` | Đưa `backend/supabase/functions` lên server |
| `scripts/backup.sh`, `scripts/restore.sh` | Sao lưu lên Object Storage, kiểm tra và khôi phục |
| `scripts/refresh-reco.sh` | Tính lại điểm danh sách chung (trending/top) và co-watch của gợi ý |
| `systemd/` | Lịch sao lưu hằng ngày, media-sync, làm mới điểm gợi ý mỗi giờ |

Không có trong bộ này (app không dùng): Realtime, Storage của Supabase (video nằm ở Yandex Object
Storage + CDN, xem `docs/video-pipeline.md`), imgproxy, pooler Supavisor, Logs/Analytics.

Quy ước trong tài liệu: `example.ru` là tên miền của bạn, `203.0.113.10` là IP tĩnh của VM,
`deploy` là tên người dùng Linux trên VM, mã nguồn nằm ở `/opt/phim-ngan-ai`, dữ liệu ở
`/srv/phim-ngan-ai`.

---

## 1. Chuẩn bị

- Tài khoản Yandex Cloud (https://console.yandex.cloud) có **платёжный аккаунт** (đăng ký theo ИП).
- Một tên miền (ví dụ ở reg.ru, nic.ru) và quyền sửa bản ghi DNS.
- Trên máy của bạn: một khoá SSH. Chưa có thì tạo:
  ```bash
  ssh-keygen -t ed25519 -C "phim-ngan-ai"     # khoá công khai: ~/.ssh/id_ed25519.pub
  ```
- Yandex Cloud Postbox để gửi email mã đăng nhập (mục 10) và terminal T-Kassa
  (xem `docs/payments-tkassa.md`). Có thể làm sau, server vẫn chạy được (chưa có SMTP thì không gửi được mã).

## 2. Tạo máy ảo trên Yandex Cloud

### 2.1. Nhóm bảo mật (tường lửa)

**Virtual Private Cloud → Группы безопасности → Создать группу**, tên `phim-ngan-ai-web`, mạng `default`.

Входящий трафик (chỉ 3 cổng, **không** mở 5432, 3000, 8000):

| Протокол | Порт | Источник | CIDR | Để làm gì |
| --- | --- | --- | --- | --- |
| TCP | 22 | CIDR | IP nhà bạn `/32` (IP hay đổi thì `0.0.0.0/0`, SSH chỉ nhận khoá) | SSH |
| TCP | 80 | CIDR | `0.0.0.0/0` | Let's Encrypt + chuyển sang HTTPS |
| TCP | 443 | CIDR | `0.0.0.0/0` | HTTPS |
| UDP | 443 | CIDR | `0.0.0.0/0` | HTTP/3 (không bắt buộc) |

Исходящий трафик: **Любой** протокол, mọi cổng, `0.0.0.0/0` (VM cần tải image Docker, gói npm,
gửi email qua Postbox, gọi T-Bank, Object Storage). Thiếu dòng này thì VM không ra được Internet.

### 2.2. IP tĩnh

**Virtual Private Cloud → IP-адреса → Зарезервировать адрес**, vùng giống VM (ví dụ `ru-central1-a`).
IP động sẽ đổi khi VM dừng, làm hỏng DNS.

### 2.3. Tạo VM

**Compute Cloud → Виртуальные машины → Создать виртуальную машину**:

- **Образ загрузочного диска**: Ubuntu 24.04 LTS.
- **Расположение**: `ru-central1-a` (hoặc `-b`, `-d`), cùng vùng với IP tĩnh.
- **Диски**: SSD (`network-ssd`), **40 GB** (khoảng 1 000 người dùng/ngày) đến **80 GB** (thoải mái hơn).
  Video không nằm trên VM nên đĩa chủ yếu cho database, image Docker và bản sao lưu.
- **Вычислительные ресурсы → Своя конфигурация**: 2 vCPU, **гарантированная доля vCPU 100%**,
  RAM **4 GB** (tối thiểu) hoặc **8 GB** (khuyên dùng). **Không** chọn прерываемая (VM bị tắt bất kỳ lúc nào).
- **Сетевые настройки**: подсеть mặc định; **Публичный IP-адрес → Список** → IP tĩnh ở bước 2.2;
  **Группы безопасности** → `phim-ngan-ai-web` (bỏ nhóm mặc định).
- **Доступ**: **SSH-ключ**, **Логин** `deploy` (không dùng `root`), dán nội dung `~/.ssh/id_ed25519.pub`.
- Đặt tên `phim-ngan-ai-prod` → **Создать ВМ**.

### 2.4. Chụp đĩa theo lịch (lớp bảo vệ thứ hai)

**Compute Cloud → Снимки дисков → Расписания снимков → Создать**: mỗi ngày, giữ 7 bản, chọn đĩa của VM.
Snapshot cứu được cả VM (hệ điều hành, `.env`, chứng chỉ). Bản sao lưu database ở mục 12 vẫn bắt buộc:
nó nằm ngoài VM và khôi phục được từng database.

## 3. DNS

Tại nơi quản lý tên miền (hoặc Yandex Cloud DNS), thêm:

| Tên | Loại | Giá trị | TTL |
| --- | --- | --- | --- |
| `api` | A | `203.0.113.10` | 300 |
| `studio` | A | `203.0.113.10` | 300 |
| `@` (tên miền chính, trang web bán VIP) | A | `203.0.113.10` | 300 |

Kiểm tra từ máy bạn: `dig +short api.example.ru` phải ra IP của VM. Caddy chỉ lấy được chứng chỉ HTTPS
khi DNS đã đúng và cổng 80/443 đã mở.

## 4. Cài đặt trên VM

```bash
ssh deploy@203.0.113.10

sudo apt update && sudo apt -y full-upgrade
sudo timedatectl set-timezone Europe/Moscow
# Docker + Compose v2 từ kho Ubuntu (qua mirror của Yandex, không phụ thuộc download.docker.com),
# cùng các công cụ script cần
sudo apt -y install docker.io docker-compose-v2 git rsync curl openssl s3cmd unattended-upgrades
sudo usermod -aG docker deploy          # dùng docker không cần sudo
exit                                    # đăng nhập lại để nhóm docker có hiệu lực
ssh deploy@203.0.113.10
docker compose version                  # cần v2.20 trở lên

# VM 4 GB: thêm 2 GB swap cho an toàn
sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile && sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# thư mục mã nguồn và dữ liệu (tạo trước để thuộc deploy, không phải root)
sudo mkdir -p /opt/phim-ngan-ai /srv/phim-ngan-ai/functions /srv/phim-ngan-ai/snippets
sudo chown -R deploy:deploy /opt/phim-ngan-ai /srv/phim-ngan-ai
```

Cập nhật bảo mật Ubuntu tự cài nhờ `unattended-upgrades`. Muốn bật `ufw` thì nhớ: cổng Docker công bố
không đi qua `ufw`; bộ này chỉ công bố 80/443 ra ngoài, các cổng khác chỉ ở `127.0.0.1`, và nhóm bảo mật
của Yandex mới là tường lửa chính.

**Nếu `docker compose pull` báo lỗi khi tải từ Docker Hub** (403, timeout): dùng một mirror Docker Hub,
ví dụ tạo registry kiểu *Remote* nguồn Docker Hub trong **Yandex Cloud Registry**
(https://yandex.cloud/ru/docs/cloud-registry/operations/registry/remote), hoặc mirror công khai
`mirror.gcr.io`, rồi:

```bash
echo '{ "registry-mirrors": ["https://mirror.gcr.io"] }' | sudo tee /etc/docker/daemon.json
sudo systemctl restart docker
```

## 5. Đưa mã nguồn lên VM

Server chỉ cần `deploy/` và `backend/`. Cách 1, qua git (khuyên dùng):

```bash
git clone <địa chỉ repo của bạn> /opt/phim-ngan-ai
```

Cách 2, chép từ máy bạn (chạy trên máy bạn, trong thư mục dự án):

```bash
rsync -av --delete --chmod=Do+rx,Fo+r --exclude node_modules --exclude .env --exclude functions.env \
  --exclude 'supabase/.temp' --exclude 'supabase/.branches' --exclude 'supabase/functions/.env*' \
  deploy backend deploy@203.0.113.10:/opt/phim-ngan-ai/
```

`--chmod=Do+rx,Fo+r` cho mọi user đọc được file (giữ nguyên quyền chạy của script): Postgres trong
container chạy các file `deploy/volumes/db/*.sql` bằng user `postgres` (uid khác chủ file), file chỉ
đọc được bởi chủ (600) thì khởi tạo database lỗi «Permission denied». `scripts/generate-keys.sh` ở
bước sau cũng tự sửa quyền các file trong `deploy/volumes/`.

## 6. Tạo cấu hình

```bash
cd /opt/phim-ngan-ai/deploy
scripts/generate-keys.sh --domain example.ru --email admin@example.ru --data-dir /srv/phim-ngan-ai
```

Script tạo `deploy/.env` (chmod 600) với mật khẩu Postgres, `JWT_SECRET`, `ANON_KEY`, `SERVICE_ROLE_KEY`,
mật khẩu Studio, địa chỉ gửi email `noreply@<tên miền>`, và `deploy/functions.env` (chép từ mẫu).
Nó in ra `ANON_KEY` cho app.

Sau đó:

1. **Cất một bản `.env` vào nơi an toàn ngoài VM** (trình quản lý mật khẩu, ổ mã hoá). Mất `JWT_SECRET`
   thì phải sinh khoá mới và phát hành lại app với `ANON_KEY` mới.
2. Mở `.env` xem lại các mục còn lại: giới hạn tần suất, `STUDIO_ALLOW_IPS`, `PG_SHARED_BUFFERS`
   (VM 8 GB: `2GB` / `4GB`), mục sao lưu (điền ở mục 12).
3. `SMTP_USER` / `SMTP_PASS` trong `.env`: điền khi đã cài Postbox (mục 10). `functions.env`: điền khi có
   terminal T-Kassa (mục 9).

Nguyên tắc: không commit, không gửi `.env` / `functions.env` qua chat hay email. `SERVICE_ROLE_KEY` toàn
quyền với database: chỉ nằm trên server. `ANON_KEY` là khoá công khai, được phép nằm trong app.

## 7. Khởi động

```bash
cd /opt/phim-ngan-ai/deploy
docker compose pull            # lần đầu tải khoảng 3–4 GB
scripts/deploy-functions.sh    # chép bộ định tuyến "main" + các hàm (container functions cần có trước khi chạy)
docker compose up -d
docker compose ps              # chờ 1–2 phút tới khi mọi dịch vụ "healthy"/"running"
```

Lần đầu Postgres khởi tạo `/srv/phim-ngan-ai/db/data`, Auth tạo bảng `auth.*`, Caddy lấy chứng chỉ
HTTPS (xem `docker compose logs -f caddy`).

Kiểm tra trên VM và từ máy bạn:

```bash
curl -s http://127.0.0.1:8000/auth/v1/health -H "apikey: <ANON_KEY>"      # trên VM, không qua HTTPS
curl -s https://api.example.ru/auth/v1/health -H "apikey: <ANON_KEY>"     # từ ngoài: {"version":...}
```

Mở `https://studio.example.ru`, đăng nhập bằng `DASHBOARD_USERNAME` / `DASHBOARD_PASSWORD` trong `.env`.

## 8. Áp migration (cấu trúc database)

```bash
cd /opt/phim-ngan-ai/deploy
scripts/apply-migrations.sh --dry-run    # xem migration nào sẽ chạy
scripts/apply-migrations.sh
```

- Áp `backend/supabase/migrations/*.sql` theo thứ tự tên, mỗi file trong một transaction (lỗi thì file đó
  không để lại gì). Sổ ghi chép là bảng `supabase_migrations.schema_migrations`, giống supabase CLI:
  chạy lại bao nhiêu lần cũng chỉ áp file mới.
- Chạy bằng vai trò `postgres` như supabase CLI trên máy dev.
- **Mọi thay đổi cấu trúc database đều qua file migration** (không tạo bảng tay trong Studio): sao lưu
  và khôi phục dựa vào điều này.
- `backend/supabase/seed.sql` là dữ liệu mẫu, **không** chạy trên server. Phim thật: nhập qua Studio
  hoặc `backend/scripts/import-csv.mjs`.

Cách khác từ máy bạn bằng supabase CLI (cùng bảng sổ ghi chép), qua SSH tunnel:

```bash
ssh -N -L 54329:127.0.0.1:5432 deploy@203.0.113.10 &
npx supabase migration list --db-url "postgresql://postgres:<POSTGRES_PASSWORD>@127.0.0.1:54329/postgres"
```

## 9. Edge Functions và secrets

```bash
cd /opt/phim-ngan-ai/deploy
nano functions.env                      # secrets T-Kassa, xem chú thích trong file
scripts/deploy-functions.sh --dry-run   # xem hàm nào, hàm nào bỏ kiểm tra JWT, biến nào còn thiếu
scripts/deploy-functions.sh
```

Script chép `backend/supabase/functions/*` vào `/srv/phim-ngan-ai/functions` (không chép `.env*`),
sinh `functions.config.json` rồi khởi động lại container `functions`. Gọi hàm ở
`https://api.example.ru/functions/v1/<tên hàm>`.

- **Secrets** nằm trong `deploy/functions.env` (giống "Edge Functions → Secrets" của Supabase cloud).
  Tên biến và ý nghĩa: `backend/supabase/functions/env.tkassa.example`.
  Sửa xong chạy lại `scripts/deploy-functions.sh` (hoặc `docker compose up -d functions`).
  Studio tự host không sửa được secrets.
- **Kiểm tra JWT**: `FUNCTIONS_VERIFY_JWT=true` nên mọi hàm đòi JWT của người dùng, trừ hàm khai báo
  `[functions.<tên>] verify_jwt = false` trong `backend/supabase/config.toml` (script đọc file này,
  cùng quy ước với supabase CLI) hoặc có tên trong `FUNCTIONS_NO_VERIFY_JWT` của `.env`.
  Phải có: `tkassa-notify` (T-Bank gọi, kiểm Token).
- Script **từ chối chạy** nếu `functions.env` có cờ chỉ dành cho máy dev: `IAP_ALLOW_UNVERIFIED=true`,
  `TKASSA_DEV_AUTOCONFIRM=true`.
- Container `functions` tải gói `npm:` ở lần gọi đầu (cần Internet), lưu cache trong volume `deno-cache`.

## 10. Đăng nhập bằng email (mã 6 số, SMTP ở Nga)

Người dùng mở app lần đầu được tạo **tài khoản ẩn danh**; "lưu tài khoản" là gắn email bằng mã 6 số gửi
tới email đó, đăng nhập trên máy khác cũng bằng mã gửi tới email. Cùng email đó dùng trên trang web mua VIP
và nhận hóa đơn điện tử 54-ФЗ của T-Kassa. Không có đăng nhập bằng số điện thoại / SMS.

Auth tự gửi email qua SMTP. Dữ liệu cá nhân (email) phải ở lại Nga (152-ФЗ), nên dùng dịch vụ gửi thư
ở Nga: **Yandex Cloud Postbox** (khuyên dùng, cùng tài khoản Yandex Cloud). Thay thế: Unisender Go
(https://go.unisender.ru) — chỉ cần đổi các biến `SMTP_*` theo thông số SMTP trong trang quản trị của họ.

### 10.1. Cài Postbox

1. **Cloud Postbox → Создать адрес**: tên miền gửi thư (ví dụ `example.ru`), «Настройка подписи писем
   (DKIM)» → **Простая**. Trang của địa chỉ hiện 2 bản ghi **CNAME** cho DKIM: thêm vào DNS của tên miền,
   chờ trạng thái `Success` (bấm «Запустить проверку» nếu sau 24 giờ vẫn chưa). Nên thêm cả SPF/DMARC
   theo hướng dẫn của Postbox để thư không rơi vào thư rác.
2. **Identity and Access Management → Сервисные аккаунты → Создать**: `phim-postbox`, vai trò
   **`postbox.sender`**, cùng **каталог** với địa chỉ ở bước 1 (khác каталог thì gửi bị lỗi).
3. Service account → **Создать новый ключ → Создать API-ключ**, область действия **`yc.postbox.send`**.
   Идентификатор ключа → `SMTP_USER`, секретный ключ → `SMTP_PASS` (chỉ hiện một lần).
4. **Hạn mức**: mặc định Postbox chỉ cho **200 thư / 24 giờ** và **1 thư / giây**. Xin tăng (Квоты, hoặc
   hỏi hỗ trợ) **trước khi** mở app cho người xem, nếu không người dùng mới sẽ không nhận được mã.

Trong `deploy/.env` (generate-keys.sh đã điền `SMTP_ADMIN_EMAIL=noreply@<tên miền>`, `SMTP_HOST`):

| Biến `.env` | Biến của Auth | Giá trị |
| --- | --- | --- |
| `SMTP_HOST`, `SMTP_PORT` | `GOTRUE_SMTP_HOST`, `GOTRUE_SMTP_PORT` | `postbox.cloud.yandex.net`, `465` (SMTPS; hoặc `587` STARTTLS) |
| `SMTP_USER`, `SMTP_PASS` | `GOTRUE_SMTP_USER`, `GOTRUE_SMTP_PASS` | идентификатор / секретный ключ của API-ключ ở bước 3 |
| `SMTP_ADMIN_EMAIL` | `GOTRUE_SMTP_ADMIN_EMAIL` | địa chỉ người gửi, thuộc tên miền đã xác minh, ví dụ `noreply@example.ru` |
| `SMTP_SENDER_NAME` | `GOTRUE_SMTP_SENDER_NAME` | tên hiển thị, ví dụ `DramaRU` |
| `MAILER_OTP_EXP` | `GOTRUE_MAILER_OTP_EXP` | `600` (mẫu thư ghi "Код действует 10 минут") |
| `SMTP_MAX_FREQUENCY` | `GOTRUE_SMTP_MAX_FREQUENCY` | `60s` giữa hai thư cho cùng một người |
| `RATE_LIMIT_EMAIL_SENT` | `GOTRUE_RATE_LIMIT_EMAIL_SENT` | `300` thư / giờ cho cả hệ thống (mặc định của Auth chỉ 30) |
| `ENABLE_ANONYMOUS_USERS` | `GOTRUE_EXTERNAL_ANONYMOUS_USERS_ENABLED` | `true` |
| `DISABLE_SIGNUP` | `GOTRUE_DISABLE_SIGNUP` | `false` (tài khoản ẩn danh cũng là đăng ký) |

Đặt cố định trong `docker-compose.yml` (không cần sửa): email bật, **xác nhận email bật**
(`GOTRUE_MAILER_AUTOCONFIRM=false`: không có mã thì không gắn được email), mã 6 số, đổi email cần mã ở cả
email cũ và mới, số điện thoại tắt (`GOTRUE_EXTERNAL_PHONE_ENABLED=false`, `GOTRUE_SMS_AUTOCONFIRM=false`).

Sửa `.env` xong: `docker compose up -d auth`.

### 10.2. Mẫu thư tiếng Nga

Thư chỉ có mã `{{ .Token }}`, không có link, nội dung trong `backend/supabase/templates/otp.html` (cùng file
`backend/supabase/config.toml` dùng khi chạy trên máy). Auth tải mẫu qua HTTP từ dịch vụ `mail-templates`
(Caddy phục vụ thư mục đó, chỉ trong mạng Docker). Tiêu đề thư nằm ở các dòng `GOTRUE_MAILER_SUBJECTS_*` trong
`docker-compose.yml`. Sửa mẫu xong: chép mã nguồn lên VM (mục 5) rồi `docker compose restart auth`.

### 10.3. Tài khoản cho người duyệt App Store

Người duyệt của Apple không đọc được hộp thư của bạn, nên cần một tài khoản đăng nhập bằng **email + mật
khẩu** (nút phụ «Войти с паролем» trong app) có VIP dài hạn. Tạo bằng `backend/scripts/create-demo-account.mjs`,
hướng dẫn và nội dung dán vào App Store Connect: `docs/app-store-review.md`. Đổi mật khẩu sau khi duyệt xong.

### 10.4. Thử từ máy bạn

Thay `<ANON_KEY>` và email thật của bạn:

```bash
API=https://api.example.ru; KEY=<ANON_KEY>; EMAIL=ban@example.com
# 1) tạo tài khoản ẩn danh, lấy access_token
TOKEN=$(curl -s -X POST "$API/auth/v1/signup" -H "apikey: $KEY" -H 'Content-Type: application/json' -d '{}' \
  | sed -E 's/.*"access_token":"([^"]+)".*/\1/')
# 2) gắn email: Auth gửi thư «Код подтверждения email» qua Postbox
curl -s -X PUT "$API/auth/v1/user" -H "apikey: $KEY" -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d "{\"email\":\"$EMAIL\"}"
# 3) xác nhận mã trong thư: trả về phiên mới, "is_anonymous": false
curl -s -X POST "$API/auth/v1/verify" -H "apikey: $KEY" -H 'Content-Type: application/json' \
  -d "{\"type\":\"email_change\",\"email\":\"$EMAIL\",\"token\":\"<mã 6 số>\"}"
```

Lỗi thường gặp: `docker compose logs --tail=50 auth | grep -i -E "mail|smtp"` (xem mục 16).

## 11. Thanh toán T-Kassa và video CDN

- **T-Kassa**: secrets `TKASSA_*` trong `functions.env` (xem `backend/supabase/functions/env.tkassa.example`),
  `TKASSA_NOTIFY_URL=https://api.example.ru/functions/v1/tkassa-notify`. `tkassa-notify` phải có
  `verify_jwt = false` trong `backend/supabase/config.toml`; script tự áp dụng, không sửa tay
  `volumes/functions/main/index.ts`. Thử: gửi thông báo giả phải nhận `403` của chính hàm:
  ```bash
  curl -i -X POST https://api.example.ru/functions/v1/tkassa-notify \
    -H 'Content-Type: application/json' -d '{"TerminalKey":"x","Token":"y"}'
  ```
  Chi tiết: `docs/payments-tkassa.md`.
- **Video CDN**: tên miền CDN và khoá secure token lưu trong bảng `app_settings` (`cdn_base_url`,
  `cdn_secure_token`, `cdn_link_ttl_seconds`), sửa trong Studio → Table Editor. Xem `docs/video-pipeline.md`.

## 12. Sao lưu

### 12.1. Bucket và khoá

1. **Object Storage → Создать бакет**: tên ví dụ `phim-ngan-ai-backups`, доступ **ограниченный** (riêng tư)
   cho cả đọc đối tượng lẫn danh sách. Không dùng chung bucket video. Nên bật **Версионирование**.
2. **Identity and Access Management → Сервисные аккаунты → Создать**: `phim-backup`.
   Cấp quyền **trên riêng bucket** (bucket → Права доступа):
   - `storage.editor`: script tự xoá bản cũ (`BACKUP_REMOTE_KEEP_DAYS=30`), hoặc
   - an toàn hơn: `storage.uploader` (tải lên được, **không xoá được**: VM bị chiếm cũng không xoá được
     bản sao lưu) + đặt `BACKUP_REMOTE_KEEP_DAYS=0` + bucket → **Жизненный цикл** → xoá đối tượng
     sau 30 ngày.
3. Service account → **Создать новый ключ → Создать статический ключ доступа**: ghi lại
   Идентификатор ключа và Секретный ключ (chỉ hiện một lần).

### 12.2. Cấu hình

Trong `deploy/.env`:

```bash
BACKUP_S3_BUCKET=phim-ngan-ai-backups
BACKUP_S3_PREFIX=postgres
BACKUP_S3_ACCESS_KEY_ID=<Идентификатор ключа>
BACKUP_S3_SECRET_ACCESS_KEY=<Секретный ключ>
BACKUP_REMOTE_KEEP_DAYS=30      # 0 nếu dùng storage.uploader + lifecycle
BACKUP_LOCAL_KEEP_DAYS=7
```

### 12.3. Chạy thử và bật lịch hằng ngày

```bash
cd /opt/phim-ngan-ai/deploy
sudo scripts/backup.sh          # tạo /srv/phim-ngan-ai/backups/phim-ngan-ai_<thời gian>.dump và tải lên
sudo cp systemd/phim-ngan-ai-backup.* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now phim-ngan-ai-backup.timer
systemctl list-timers phim-ngan-ai-backup.timer       # lần chạy kế tiếp (04:30 giờ Moskva)
journalctl -u phim-ngan-ai-backup.service -n 50       # kết quả lần chạy gần nhất
```

(Mã nguồn không ở `/opt/phim-ngan-ai` thì sửa dòng `ExecStart` trong file `.service`. Không dùng systemd
thì cron: `30 4 * * * /opt/phim-ngan-ai/deploy/scripts/backup.sh >> /var/log/phim-backup.log 2>&1`.)

Bản sao lưu là `pg_dump` toàn bộ database `postgres` (người dùng, ví xu, VIP, giao dịch, phim...) dạng
custom của PostgreSQL, đã nén (zlib, cùng thuật toán gzip), kèm file `.sha256`. Script báo lỗi (timer hiện
`failed`) khi chưa cấu hình bucket: bản chỉ nằm trên VM là chưa an toàn.

Trước khi cập nhật lớn: `scripts/backup.sh --local-only --tag truoc-cap-nhat`.

### Làm mới điểm gợi ý

Danh sách «Популярные», «Топ», phim liên quan và «Для вас» đọc hai bảng tính sẵn
(`drama_rank_stats`, `drama_cowatch`). RPC tự tính lại khi bản cũ quá 10 phút / 6 giờ, nhưng khi đó
request đầu tiên phải chờ. Bật timer để việc này chạy nền mỗi giờ:

```sh
sudo cp /opt/stacks/dramaru.com/deploy/systemd/dramaru-reco-refresh.* /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now dramaru-reco-refresh.timer
journalctl -u dramaru-reco-refresh.service -n 20       # kết quả lần chạy gần nhất
```

Chi tiết thuật toán: [docs/recommendations.md](../docs/recommendations.md).

## 13. Khôi phục và diễn tập

### 13.1. Diễn tập hằng tháng (không ảnh hưởng hệ thống đang chạy)

```bash
cd /opt/phim-ngan-ai/deploy
sudo scripts/restore.sh --check latest
```

Tải bản mới nhất từ bucket, kiểm sha256, khôi phục thử vào database tạm `phim_restore_check` trong cùng
Postgres, in số dòng từng bảng rồi xoá database tạm. Số người dùng, phim, tập phải khớp thực tế.
Chạy lúc vắng khách (tốn CPU/đĩa vài phút).

### 13.2. Diễn tập toàn phần mỗi quý (trên VM thử)

1. Tạo VM nhỏ thứ hai theo mục 2, 4, 5. **Không** cho nó tên miền thật, **không** bật timer sao lưu,
   `functions.env` để trống, xoá `SMTP_USER` / `SMTP_PASS` trong `.env` (để không gửi email hay nhận
   thanh toán thật).
2. Chép `.env` của server thật sang, sửa `API_HOST` / `STUDIO_HOST` thành tên thử.
3. `docker compose up -d`, chờ healthy, rồi `scripts/restore.sh latest`.
4. Kiểm tra qua SSH tunnel tới Studio (`ssh -L 3000:127.0.0.1:3000 ...`), rồi xoá VM thử.

### 13.3. Khôi phục khi có sự cố

`restore.sh` chỉ khôi phục vào **database mới** (chưa chạy `apply-migrations.sh`, chưa có người dùng):
nó tự áp đúng các migration có trong bản sao lưu, nạp dữ liệu `public` + `auth`, rồi áp các migration mới hơn.

**Mất VM**: tạo VM mới (mục 2–5, cùng tên miền, trỏ DNS sang IP mới), chép lại `.env` và `functions.env`
đã cất (mục 6, cùng `JWT_SECRET` để app đang phát hành vẫn chạy), rồi:

```bash
cd /opt/phim-ngan-ai/deploy
docker compose up -d && docker compose ps     # chờ healthy
sudo scripts/restore.sh latest                # gõ KHOI PHUC để xác nhận
scripts/deploy-functions.sh
```

**Database hỏng / xoá nhầm dữ liệu trên VM đang chạy**:

```bash
cd /opt/phim-ngan-ai/deploy
sudo scripts/backup.sh --local-only --tag truoc-khoi-phuc     # nếu database còn chạy
docker compose down                                           # dừng, KHÔNG thêm -v
sudo mv /srv/phim-ngan-ai/db/data /srv/phim-ngan-ai/db/data.hong-$(date +%F)   # giữ lại để dự phòng
docker compose up -d && docker compose ps                     # Postgres + Auth tạo database mới
sudo scripts/restore.sh latest      # hoặc: sudo scripts/restore.sh /srv/phim-ngan-ai/backups/<file>.dump
```

Mọi thứ ổn vài ngày rồi mới xoá thư mục `data.hong-*`.

## 14. Bảo mật

- **Postgres không mở ra Internet**: chỉ nghe `127.0.0.1:5432` trên VM, nhóm bảo mật không có cổng 5432.
  Vào từ máy bạn bằng SSH tunnel:
  `ssh -N -L 54329:127.0.0.1:5432 deploy@203.0.113.10`, rồi kết nối
  `postgresql://postgres:<POSTGRES_PASSWORD>@127.0.0.1:54329/postgres` (DBeaver, psql, supabase CLI).
- **Studio** (`studio.example.ru`): HTTPS + mật khẩu Caddy (bcrypt). Thêm lớp nữa, chọn một:
  - giới hạn IP: `STUDIO_ALLOW_IPS=203.0.113.7/32` trong `.env` → `docker compose up -d caddy`;
  - đóng hẳn: `STUDIO_ALLOW_IPS=127.0.0.1/32` (mọi IP ngoài bị 403), xoá bản ghi DNS `studio`, và chỉ vào
    qua SSH tunnel: `ssh -N -L 3000:127.0.0.1:3000 deploy@203.0.113.10` → mở `http://localhost:3000`.
- **Kong** chỉ có các route app dùng (Auth, REST, GraphQL, Functions); không có route `/pg` (SQL tuỳ ý)
  hay Studio. `rest/v1/` (mô tả API) chỉ mở cho `service_role`.
- **Khoá**: `SERVICE_ROLE_KEY`, `JWT_SECRET`, `POSTGRES_PASSWORD` chỉ nằm trên server và nơi cất `.env`.
  Lộ khoá: sinh `.env` mới (`generate-keys.sh --force`), đổi mật khẩu Postgres bằng
  `utils/db-passwd.sh` của bộ Supabase chính thức, phát hành lại app với `ANON_KEY` mới.
- **Tiền và quyền lợi** chỉ do database quyết định (hàm `SECURITY DEFINER`, RLS không cho app ghi);
  webhook T-Kassa tự kiểm chữ ký; `deploy-functions.sh` chặn các cờ dev.
- **Dữ liệu cá nhân (152-FZ)**: database, bản sao lưu và log nằm ở Yandex Cloud (Nga). Để trống
  `OPENAI_API_KEY` (trợ lý AI của Studio gửi cấu trúc database ra nước ngoài).
- Log Docker giới hạn 5 × 20 MB mỗi dịch vụ.

## 15. Cập nhật

### 15.1. Mã của app (migration, Edge Functions)

```bash
cd /opt/phim-ngan-ai && git pull          # hoặc rsync như mục 5
cd deploy
sudo scripts/backup.sh --local-only --tag truoc-cap-nhat
scripts/apply-migrations.sh
scripts/deploy-functions.sh
docker compose up -d                      # chỉ cần khi docker-compose.yml / .env đổi
```

Sửa `Caddyfile` → `docker compose restart caddy`; sửa `volumes/api/kong.yml` → `docker compose restart kong`;
sửa `.env` → `docker compose up -d` (chỉ tạo lại container có cấu hình đổi).

### 15.2. Phiên bản Supabase (image Docker)

Phiên bản trong `docker-compose.yml` lấy đúng bản self-hosted chính thức `0.8.3` (16/10/2026). Khi Supabase ra
bản mới:

1. Đọc https://github.com/supabase/supabase/blob/master/docker/CHANGELOG.md (mục có ⚠️ là thay đổi phá vỡ).
2. `sudo scripts/backup.sh --local-only --tag truoc-nang-cap`.
3. Sửa tag image trong `docker-compose.yml` theo `docker/docker-compose.yml` mới của Supabase (và
   `docker-compose.kong.yml` cho Kong); nếu CHANGELOG ghi "requires ... update" cho `kong.yml`,
   `kong-entrypoint.sh`, `functions/main/index.ts` thì so sánh và chép phần thay đổi (giữ các chỗ đánh dấu
   "PHIM NGẮN AI" trong `main/index.ts`).
4. `docker compose pull && docker compose up -d && docker compose ps`, xem log, thử đăng nhập trong app.
5. Không đổi phiên bản lớn của Postgres (17 → 18) theo cách này: cần quy trình nâng cấp riêng của Supabase.

Supabase đã báo sẽ bỏ override Kong (Envoy là cổng mặc định mới). Khi đó có thể giữ Kong 3.9 đang ghim,
hoặc chuyển sang Envoy theo `docker/volumes/api/envoy` của bản chính thức.

## 16. Lệnh thường dùng và xử lý sự cố

```bash
cd /opt/phim-ngan-ai/deploy
docker compose ps                         # trạng thái
docker compose logs -f --tail=100 auth    # log một dịch vụ: caddy, kong, auth, rest, functions, db, studio
docker compose restart functions
docker compose exec db psql -U postgres   # SQL trên VM
df -h; docker system df                   # dung lượng đĩa
```

| Hiện tượng | Nguyên nhân hay gặp |
| --- | --- |
| Không vào được HTTPS, log caddy báo lỗi ACME | DNS chưa trỏ đúng IP, hoặc nhóm bảo mật chưa mở 80/443 |
| App báo lỗi khi gửi mã email, log auth có `smtp` / `535` / `dial tcp` | `SMTP_USER` / `SMTP_PASS` sai (API-ключ cần область `yc.postbox.send`, service account cần vai trò `postbox.sender`), hoặc VM không ra được cổng 465/587 |
| Postbox từ chối thư (log auth có lỗi từ máy chủ SMTP) | `SMTP_ADMIN_EMAIL` không thuộc tên miền đã xác minh DKIM, service account khác каталог với địa chỉ, hoặc đã hết hạn mức thư / ngày (mục 10.1) |
| Thư tới nhưng là mẫu tiếng Anh | Auth không tải được mẫu: `docker compose ps mail-templates`, `docker compose logs auth \| grep -i template` |
| `functions` trả 404 `NOT_FOUND` | Chưa chạy `scripts/deploy-functions.sh` hoặc sai tên hàm |
| Lỗi `over_email_send_rate_limit` / `over_request_rate_limit` | Chạm `RATE_LIMIT_*` trong `.env` |
| App báo `Invalid API key` / JWT lỗi | `ANON_KEY` trong app khác `.env`, hoặc đã đổi `JWT_SECRET` |
| Container bị dừng vì thiếu RAM (`docker inspect ... OOMKilled`) | VM 4 GB: thêm swap, giảm `PG_SHARED_BUFFERS` hoặc nâng lên 8 GB |

## Trang web bán VIP

Trang web (`https://example.ru`, biến `SITE_URL` trong `.env`) là file tĩnh: build trên máy bạn từ
thư mục `web/`, chép lên VM, Caddy phục vụ (khối cuối `Caddyfile`, thư mục `web/dist` gắn vào
container ở `/srv/web`, chỉ đọc). Trên VM không cần Node.js và không có code nào của trang web chạy.
Chi tiết các trang, cấu hình và bảo mật: `web/README.md`.

1. **DNS**: bản ghi A `@` trỏ về IP của VM (mục 3).
2. **Một lần trên VM**, tạo thư mục trước khi `docker compose up` (nếu không Docker tự tạo thư mục
   thuộc root, rsync của người dùng `deploy` sẽ không ghi được):
   ```bash
   mkdir -p /opt/phim-ngan-ai/web/dist
   ```
3. **Trên máy bạn**: điền `web/config.prod.json` (mẫu `web/config.example.json`: `SITE_URL`, `SUPABASE_URL` =
   `https://api.example.ru`, `SUPABASE_ANON_KEY` = `ANON_KEY` của `.env`, thông tin ИП), rồi:
   ```bash
   cd web
   npm ci --ignore-scripts
   npm run build:release
   rsync -av --delete dist/ deploy@203.0.113.10:/opt/phim-ngan-ai/web/dist/
   ```
   `build:release` dừng nếu văn bản pháp lý còn là bản nháp, thiếu thông tin ИП hoặc khóa trong
   cấu hình là khóa bí mật. Cập nhật trang web về sau chỉ cần chạy lại hai lệnh cuối, không phải
   khởi động lại Caddy.
4. **T-Kassa** trong `functions.env`, rồi `docker compose up -d functions`:
   ```bash
   TKASSA_SUCCESS_URL=https://example.ru/pay/success/?order={orderId}
   TKASSA_FAIL_URL=https://example.ru/pay/fail/?order={orderId}
   ```
5. **Kiểm tra từ máy bạn**:
   ```bash
   curl -sI https://example.ru/ | grep -i -E "^HTTP|content-security|x-frame|strict-transport"
   curl -sI https://example.ru/khong-co | head -1          # 404
   ```
   Mở `https://example.ru/login/`, đăng nhập bằng email của bạn, mua thử một gói bằng terminal `DEMO`
   và thẻ thử (`docs/payments-tkassa.md`, mục 4): sau khi trả tiền phải về trang «Оплата прошла».

Header bảo mật của trang web (đặt trong `Caddyfile`): HTTPS + HSTS, không cho nhúng vào khung
(`frame-ancestors 'none'`, `X-Frame-Options`), `nosniff`, `Referrer-Policy`, `Permissions-Policy`.
Content-Security-Policy đầy đủ (chỉ script của chính trang; chỉ gọi tới API và CDN video) nằm trong
từng trang, sinh từ `web/config.prod.json` (`SUPABASE_URL`, `VIDEO_ORIGINS`).

## 17. Nguồn gốc

Bộ này dựa trên cấu hình Docker chính thức của Supabase (giấy phép Apache-2.0, (c) Supabase), commit
[`831d630`](https://github.com/supabase/supabase/tree/831d6302c7361c0a5115a91e953bdf084eb85330/docker)
(self-hosted 0.8.3): `docker-compose.yml`, `docker-compose.kong.yml`, `docker-compose.caddy.yml`,
`volumes/api/kong.yml`, `volumes/api/kong-entrypoint.sh`, `volumes/db/*.sql`,
`volumes/functions/main/index.ts`, `volumes/functions/deno.jsonc`, `volumes/proxy/caddy/Caddyfile`.
Mỗi file chép lại ghi rõ nguồn và các chỗ đã sửa ở đầu file. Tài liệu chính thức:
https://supabase.com/docs/guides/self-hosting/docker,
https://yandex.cloud/ru/docs/postbox/operations/send-email,
https://supabase.com/docs/guides/self-hosting/self-hosted-functions.
