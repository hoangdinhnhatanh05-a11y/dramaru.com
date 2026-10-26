#!/usr/bin/env bash
# Tạo deploy/.env từ deploy/.env.example: sinh mật khẩu, JWT_SECRET, ANON_KEY, SERVICE_ROLE_KEY,
# mật khẩu Studio; điền tên miền và địa chỉ gửi email (noreply@<tên miền>). Tạo luôn functions.env nếu chưa có.
#
#   scripts/generate-keys.sh --domain example.ru --email admin@example.ru
#   scripts/generate-keys.sh --domain example.ru --email admin@example.ru --data-dir /srv/phim-ngan-ai
#
# Tuỳ chọn:
#   --domain D        tên miền chính: API_HOST=api.D, STUDIO_HOST=studio.D, SITE_URL=https://D
#   --api-host H      đặt API_HOST riêng (mặc định api.<domain>)
#   --studio-host H   đặt STUDIO_HOST riêng (mặc định studio.<domain>)
#   --email E         ACME_EMAIL (email nhận thông báo chứng chỉ HTTPS)
#   --data-dir DIR    DATA_DIR (mặc định giữ /srv/phim-ngan-ai của .env.example)
#   --out FILE        ghi ra file khác (mặc định deploy/.env)
#   --force           ghi đè file đã có (bản cũ được giữ lại thành <file>.bak-<thời gian>)
#
# Chỉ cần openssl (có sẵn trên Ubuntu). Cách ký JWT giống utils/generate-keys.sh của Supabase:
#   https://github.com/supabase/supabase/blob/831d6302c7361c0a5115a91e953bdf084eb85330/docker/utils/generate-keys.sh
# Script không in bí mật ra màn hình, chỉ in ANON_KEY (công khai, cần cho app).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEPLOY_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'LỖI: %s\n' "$*" >&2; exit 1; }

usage() {
  # in phần chú thích đầu file (từ dòng 2 tới dòng đầu tiên không bắt đầu bằng #)
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

domain=""
api_host=""
studio_host=""
email=""
data_dir=""
out="$DEPLOY_DIR/.env"
force=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --domain) domain="${2:?thiếu giá trị cho --domain}"; shift 2 ;;
    --api-host) api_host="${2:?thiếu giá trị cho --api-host}"; shift 2 ;;
    --studio-host) studio_host="${2:?thiếu giá trị cho --studio-host}"; shift 2 ;;
    --email) email="${2:?thiếu giá trị cho --email}"; shift 2 ;;
    --data-dir) data_dir="${2:?thiếu giá trị cho --data-dir}"; shift 2 ;;
    --out) out="${2:?thiếu giá trị cho --out}"; shift 2 ;;
    --force) force=true; shift ;;
    -h|--help) usage 0 ;;
    *) printf 'Tham số lạ: %s\n\n' "$1" >&2; usage 1 ;;
  esac
done

command -v openssl >/dev/null 2>&1 || die "Thiếu openssl (sudo apt install openssl)"

[[ -n "$domain" || ( -n "$api_host" && -n "$studio_host" ) ]] \
  || die "Cần --domain (hoặc cả --api-host và --studio-host)"
[[ -n "$api_host" ]] || api_host="api.$domain"
[[ -n "$studio_host" ]] || studio_host="studio.$domain"
[[ -n "$email" ]] || die "Cần --email (email nhận thông báo chứng chỉ HTTPS)"

host_re='^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'
for h in "$api_host" "$studio_host"; do
  [[ "$h" =~ $host_re ]] || die "Tên miền không hợp lệ: $h (tên miền tiếng Nga .рф: dùng dạng punycode xn--...)"
done
[[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || die "Email không hợp lệ: $email"
if [[ -n "$data_dir" && "$data_dir" != /* ]]; then
  die "--data-dir phải là đường dẫn tuyệt đối"
fi

template="$DEPLOY_DIR/.env.example"
[[ -f "$template" ]] || die "Không thấy $template"

# Postgres trong container chạy các file khởi tạo deploy/volumes/db/*.sql bằng user postgres (uid
# khác chủ file), Kong và Edge Functions cũng đọc file mount từ deploy/volumes. File chỉ chủ đọc
# được (600, ví dụ chép bằng rsync từ máy khác) làm lần khởi tạo database đầu tiên lỗi
# "Permission denied". Các file này không chứa bí mật (mật khẩu lấy từ biến môi trường).
if find "$DEPLOY_DIR/volumes" -type d -exec chmod a+rx {} + \
    && find "$DEPLOY_DIR/volumes" -type f -exec chmod a+r {} +; then
  log "Đã cho mọi user đọc các file trong $DEPLOY_DIR/volumes"
else
  log "CẢNH BÁO: không sửa được quyền đọc trong $DEPLOY_DIR/volumes; chạy: chmod -R a+rX $DEPLOY_DIR/volumes"
fi

if [[ -e "$out" && "$force" != true ]]; then
  die "$out đã tồn tại. Sinh lại khoá sẽ làm app và database đang chạy hỏng; nếu chắc chắn thì thêm --force."
fi

# ---------------------------------------------------------------- sinh giá trị

# Chuỗi chữ + số ngẫu nhiên dài đúng $1 ký tự (an toàn khi ghép vào URL kết nối Postgres)
rand_alnum() {
  local len="$1" s=""
  while [[ ${#s} -lt $len ]]; do
    s="$s$(openssl rand -base64 96 | tr -dc 'A-Za-z0-9')"
  done
  printf '%s' "${s:0:$len}"
}

# Như rand_alnum nhưng chắc chắn có cả chữ cái lẫn chữ số (yêu cầu mật khẩu Studio)
rand_password() {
  local p
  while true; do
    p="$(rand_alnum "$1")"
    if [[ "$p" =~ [A-Za-z] && "$p" =~ [0-9] ]]; then
      printf '%s' "$p"
      return 0
    fi
  done
}

base64_url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# JWT HS256 ký bằng $jwt_secret
jwt_hs256() {
  local payload="$1" header signing sig
  header="$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | base64_url)"
  signing="$header.$(printf '%s' "$payload" | base64_url)"
  sig="$(printf '%s' "$signing" | openssl dgst -sha256 -hmac "$jwt_secret" -binary | base64_url)"
  printf '%s.%s' "$signing" "$sig"
}

postgres_password="$(rand_alnum 40)"
jwt_secret="$(rand_alnum 64)"
dashboard_password="$(rand_password 32)"
pg_meta_crypto_key="$(rand_alnum 48)"

# Khoá anon được đóng gói trong app: hạn 10 năm để bản app cũ không hỏng (bản gốc của Supabase: 5 năm).
iat="$(date +%s)"
exp=$(( iat + 10 * 365 * 24 * 3600 ))
anon_key="$(jwt_hs256 "{\"role\":\"anon\",\"iss\":\"supabase\",\"iat\":$iat,\"exp\":$exp}")"
service_role_key="$(jwt_hs256 "{\"role\":\"service_role\",\"iss\":\"supabase\",\"iat\":$iat,\"exp\":$exp}")"

# ---------------------------------------------------------------- ghi .env

umask 077
tmp="$(mktemp "${out}.tmp.XXXXXX")"
trap 'rm -f "$tmp"' EXIT

# Thay giá trị theo tên biến bằng awk (đọc qua ENVIRON nên ký tự đặc biệt không bị hiểu sai).
K_POSTGRES_PASSWORD="$postgres_password" \
K_JWT_SECRET="$jwt_secret" \
K_ANON_KEY="$anon_key" \
K_SERVICE_ROLE_KEY="$service_role_key" \
K_DASHBOARD_PASSWORD="$dashboard_password" \
K_PG_META_CRYPTO_KEY="$pg_meta_crypto_key" \
K_API_HOST="$api_host" \
K_STUDIO_HOST="$studio_host" \
K_ACME_EMAIL="$email" \
K_SITE_URL="${domain:+https://$domain}" \
K_SMTP_ADMIN_EMAIL="${domain:+noreply@$domain}" \
K_DATA_DIR="$data_dir" \
awk '
  match($0, /^[A-Z0-9_]+=/) {
    key = substr($0, 1, RLENGTH - 1)
    if (("K_" key) in ENVIRON && ENVIRON["K_" key] != "") {
      print key "=" ENVIRON["K_" key]
      next
    }
  }
  { print }
' "$template" > "$tmp"

if grep -qE '^[A-Z0-9_]+=.*__CHANGE_ME__' "$tmp"; then
  die "Còn giá trị mẫu chưa được thay trong $out (lỗi script)."
fi

if [[ -e "$out" ]]; then
  backup="$out.bak-$(date +%Y%m%d-%H%M%S)"
  cp -p "$out" "$backup"
  log "Đã giữ bản cũ: $backup"
fi
mv "$tmp" "$out"
trap - EXIT
chmod 600 "$out"
log "Đã ghi $out (chmod 600)"

# functions.env cho secrets của Edge Functions (không ghi đè nếu đã có)
fn_env="$(dirname "$out")/functions.env"
if [[ ! -e "$fn_env" && -f "$DEPLOY_DIR/functions.env.example" ]]; then
  cp "$DEPLOY_DIR/functions.env.example" "$fn_env"
  chmod 600 "$fn_env"
  log "Đã tạo $fn_env từ functions.env.example: điền secrets của T-Kassa vào đó"
fi

cat >&2 <<EOF

Xong. Việc tiếp theo:
  1. Mở $out, xem lại mục "Sao lưu" và giới hạn tần suất.
  2. API_HOST=$api_host và STUDIO_HOST=$studio_host phải có bản ghi DNS A trỏ về IP của VM.
  3. Đăng nhập Studio: tài khoản DASHBOARD_USERNAME / DASHBOARD_PASSWORD trong $out.
  4. app/env/prod.json:
       "SUPABASE_URL": "https://$api_host",
       "SUPABASE_ANON_KEY": dòng ANON_KEY bên dưới (khoá công khai, được phép nằm trong app)

ANON_KEY=$anon_key
EOF
