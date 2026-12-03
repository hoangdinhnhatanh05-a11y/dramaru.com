#!/usr/bin/env bash
# Triển khai Edge Functions: chép backend/supabase/functions vào DATA_DIR/functions (thư mục
# container functions đọc), sinh functions.config.json (verify_jwt từng hàm) rồi khởi động lại
# container functions để nhận mã và secrets mới.
#
#   scripts/deploy-functions.sh
#   scripts/deploy-functions.sh --dry-run
#
# Tuỳ chọn:
#   --src DIR        thư mục mã hàm (mặc định backend/supabase/functions)
#   --config FILE    config.toml để đọc verify_jwt (mặc định backend/supabase/config.toml)
#   --dry-run        chỉ in việc sẽ làm
#   --force          vẫn triển khai khi functions.env có IAP_ALLOW_UNVERIFIED=true
#
# Quy ước giống supabase CLI:
#   - mỗi thư mục con là một hàm, gọi ở https://<API_HOST>/functions/v1/<tên thư mục>
#   - thư mục bắt đầu bằng "_" (ví dụ _shared) là mã dùng chung, được chép nhưng không phải hàm
#   - [functions.<tên>] verify_jwt = false trong config.toml: hàm nhận request không có JWT
#     (webhook T-Kassa) và PHẢI tự kiểm chữ ký của bên gọi
#   - file .env* trong thư mục hàm không bao giờ được chép lên server
# Secrets: deploy/functions.env (xem functions.env.example).

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  # in phần chú thích đầu file (từ dòng 2 tới dòng đầu tiên không bắt đầu bằng #)
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

src="$REPO_DIR/backend/supabase/functions"
config_toml="$REPO_DIR/backend/supabase/config.toml"
dry_run=false
force=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --src) src="${2:?thiếu giá trị cho --src}"; shift 2 ;;
    --config) config_toml="${2:?thiếu giá trị cho --config}"; shift 2 ;;
    --dry-run) dry_run=true; shift ;;
    --force) force=true; shift ;;
    -h|--help) usage 0 ;;
    *) printf 'Tham số lạ: %s\n\n' "$1" >&2; usage 1 ;;
  esac
done

require_cmd docker rsync curl
assert_env_ready
[[ -d "$src" ]] || die "Không thấy thư mục hàm: $src"

data_dir="$(env_get DATA_DIR)"
[[ "$data_dir" == /* ]] || die "DATA_DIR trong $ENV_FILE phải là đường dẫn tuyệt đối"
target="$data_dir/functions"

fn_env="$(env_get FUNCTIONS_ENV_FILE ./functions.env)"
[[ "$fn_env" == /* ]] || fn_env="$DEPLOY_DIR/${fn_env#./}"
[[ -f "$fn_env" ]] || die "Không thấy $fn_env. Tạo từ mẫu: cp $DEPLOY_DIR/functions.env.example $fn_env && chmod 600 $fn_env"

# Cờ chỉ dành cho máy dev: bật trên server là mất tiền / mất an toàn
dev_flags="$(grep -E '^[[:space:]]*(IAP_ALLOW_UNVERIFIED|TKASSA_DEV_AUTOCONFIRM|TKASSA_DEMO_POLL_ONLY)[[:space:]]*=[[:space:]]*["'\'']?true' "$fn_env" || true)"
if [[ -n "$dev_flags" ]]; then
  printf '%s\n' "$dev_flags" | sed 's/^/  /' >&2
  if [[ "$force" != true ]]; then
    die "$fn_env có cờ chỉ dùng trên máy dev (trên: ai cũng tự cộng xu / đơn tự coi là đã trả tiền). Xoá các dòng đó (hoặc --force nếu đây là máy thử)."
  fi
  warn "Cờ dev đang bật (--force)"
fi

# PAY-3: bán thật bằng terminal DEMO thì ai có thẻ thử công khai cũng nhận VIP/xu thật.
# tkassa-init cũng từ chối cấu hình này; chặn sớm ở đây để thấy lỗi ngay khi deploy.
fn_value() { sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*[\"']?([^\"'#[:space:]]*).*/\1/p" "$fn_env" | tail -n 1; }
if [[ "$(fn_value TKASSA_CHECKOUT_ENABLED)" == true ]]; then
  if [[ "$(fn_value TKASSA_TERMINAL_KEY)" == *DEMO || "$(fn_value TKASSA_API_URL)" == https://rest-api-test.tinkoff.ru* ]]; then
    die "TKASSA_CHECKOUT_ENABLED=true (bán thật) nhưng terminal là DEMO / API thử. Dùng terminal рабочий, hoặc đặt TKASSA_CHECKOUT_ENABLED=demo để thử."
  fi
fi

# ---------------------------------------------------------------- danh sách hàm

functions=""
for d in "$src"/*/; do
  [[ -d "$d" ]] || continue
  name="$(basename "$d")"
  case "$name" in
    _*|.*) continue ;;
    main) die "Không đặt tên hàm là 'main': tên này dành cho bộ định tuyến của Edge Runtime" ;;
  esac
  [[ "$name" =~ ^[A-Za-z0-9_-]+$ ]] || die "Tên hàm chỉ được có chữ Latinh, số, _ và -: $name"
  if [[ ! -f "$d/index.ts" && ! -f "$d/index.js" && ! -f "$d/index.tsx" && ! -f "$d/index.mjs" ]]; then
    warn "Bỏ qua $name: không có index.ts"
    continue
  fi
  functions="$functions $name"
done
functions="${functions# }"
[[ -n "$functions" ]] || die "Không có hàm nào trong $src"

# verify_jwt = false trong config.toml: [functions.<tên>] ... verify_jwt = false
no_verify=""
if [[ -f "$config_toml" ]]; then
  no_verify="$(awk '
    /^[[:space:]]*\[/ {
      section = $0
      gsub(/[[:space:]"]/, "", section)
      fn = ""
      if (section ~ /^\[functions\.[A-Za-z0-9_-]+\]$/) fn = substr(section, 12, length(section) - 12)
      next
    }
    fn != "" && /^[[:space:]]*verify_jwt[[:space:]]*=[[:space:]]*false/ { print fn }
  ' "$config_toml" | sort -u | tr '\n' ' ')"
  no_verify="${no_verify% }"
else
  warn "Không thấy $config_toml: mọi hàm đều đòi JWT (trừ FUNCTIONS_NO_VERIFY_JWT trong .env)"
fi
extra_no_verify="$(env_get FUNCTIONS_NO_VERIFY_JWT | tr ',' ' ')"

log "Hàm sẽ triển khai: $functions"
log "Không kiểm JWT (config.toml): ${no_verify:-(không có)}"
[[ -z "$extra_no_verify" ]] || log "Không kiểm JWT (FUNCTIONS_NO_VERIFY_JWT): $extra_no_verify"

# ---------------------------------------------------------------- biến môi trường còn thiếu

# Biến docker-compose.yml / Edge Runtime tự cung cấp
provided=" SUPABASE_URL SUPABASE_PUBLIC_URL SUPABASE_ANON_KEY SUPABASE_SERVICE_ROLE_KEY SUPABASE_DB_URL \
SUPABASE_PUBLISHABLE_KEYS SUPABASE_SECRET_KEYS JWT_SECRET VERIFY_JWT FUNCTIONS_NO_VERIFY_JWT \
SUPABASE_FUNCTION_SLUG SB_REGION SB_EXECUTION_ID DENO_DEPLOYMENT_ID "
# Chỉ dùng trên máy dev (thiếu trên server là đúng)
dev_only=" IAP_ALLOW_UNVERIFIED TKASSA_DEV_AUTOCONFIRM TKASSA_DEMO_POLL_ONLY "
# Tên biến: Deno.env.get('X'), hoặc hàm bọc kiểu env('X') / get('X') với tên viết HOA
used_vars="$(grep -rhoE --include='*.ts' --include='*.tsx' --include='*.js' --include='*.mjs' \
  "(Deno\.env\.get|[^A-Za-z0-9_.]env|[^A-Za-z0-9_.]get)\([[:space:]]*['\"][A-Z][A-Z0-9_]{2,}['\"]" "$src" 2>/dev/null \
  | sed -E "s/.*['\"]([A-Z0-9_]+)['\"]$/\1/" | sort -u || true)"
missing=""
for var in $used_vars; do
  case "$provided$dev_only" in *" $var "*) continue ;; esac
  if ! grep -qE "^[[:space:]]*${var}=.+" "$fn_env"; then
    missing="$missing $var"
  fi
done
if [[ -n "$missing" ]]; then
  warn "Biến mã hàm có đọc nhưng chưa có giá trị trong $(basename "$fn_env"):${missing}"
  warn "(nhiều biến là tuỳ chọn, ví dụ khoá Apple/Google khi không dùng IAP)"
fi

if [[ "$dry_run" == true ]]; then
  log "--dry-run: dừng ở đây, chưa chép gì."
  exit 0
fi

# ---------------------------------------------------------------- chép mã

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT

# bộ định tuyến "main" + import map chung (deploy/volumes/functions)
cp -R "$DEPLOY_DIR/volumes/functions/." "$stage/"
# mã các hàm, kể cả _shared; không bao giờ chép .env*
rsync -a \
  --exclude '.env*' --exclude '.DS_Store' --exclude 'node_modules/' --exclude '.git/' \
  --exclude '*.test.ts' --exclude 'tests/' --exclude '*.example' \
  "$src"/ "$stage"/
# main của deploy luôn thắng (đã chặn tên hàm "main" ở trên, đây chỉ là phòng hờ)
rm -rf "$stage/main"
cp -R "$DEPLOY_DIR/volumes/functions/main" "$stage/main"

# functions.config.json: main/index.ts đọc lúc khởi động
{
  printf '{\n  "generated_by": "deploy/scripts/deploy-functions.sh",\n  "functions": {'
  sep=""
  for fn in $functions; do
    verify=true
    for nv in $no_verify; do
      [[ "$nv" != "$fn" ]] || verify=false
    done
    printf '%s\n    "%s": { "verify_jwt": %s }' "$sep" "$fn" "$verify"
    sep=","
  done
  printf '\n  }\n}\n'
} > "$stage/functions.config.json"

mkdir -p "$target" 2>/dev/null || true
[[ -w "$target" ]] || die "Không ghi được vào $target (thư mục do Docker tạo, thuộc root). Chạy: sudo chown -R $(id -un): $target"
# --delete: hàm đã xoá trong mã nguồn cũng biến mất trên server.
# Chép đè tại chỗ (không đổi tên thư mục) vì container đang gắn thư mục này.
rsync -a --delete "$stage"/ "$target"/
log "Đã chép vào $target"

# ---------------------------------------------------------------- khởi động lại

# up -d tạo lại container nếu functions.env/.env đổi; restart để nạp mã mới và functions.config.json
compose up -d functions
compose restart functions
compose up -d --wait --wait-timeout 180 functions

kong_port="$(env_get KONG_HTTP_PORT 8000)"

log "Kiểm tra nhanh (OPTIONS không có token; 401/403 = cần xác thực, 405 = chỉ nhận phương thức khác):"
failed=0
for fn in $functions; do
  code="$(curl -s --max-time 90 -o /dev/null -w '%{http_code}' -X OPTIONS "http://127.0.0.1:$kong_port/functions/v1/$fn" || true)"
  printf '  %-28s HTTP %s\n' "$fn" "$code" >&2
  case "$code" in
    2??|401|403|405) ;; # Worker đã phản hồi; endpoint có thể cần JWT hoặc chỉ nhận POST.
    *) failed=1 ;;
  esac
done
[[ "$failed" -eq 0 ]] || die "Có hàm chưa sẵn sàng; xem docker compose logs functions kong rồi triển khai lại."
log "Xong. Log: cd $DEPLOY_DIR && docker compose logs -f functions"
