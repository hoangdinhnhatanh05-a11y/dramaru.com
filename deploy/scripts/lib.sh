# shellcheck shell=bash
# Hàm dùng chung cho các script trong deploy/scripts. Không chạy trực tiếp: source "$(dirname "$0")/lib.sh"
#
# Biến môi trường để ghi đè (hiếm khi cần):
#   PHIM_ENV_FILE    đường dẫn file .env           (mặc định deploy/.env)
#   DB_CONTAINER     tên container Postgres         (mặc định supabase-db)
#   AUTH_CONTAINER   tên container Auth; để rỗng thì bỏ qua bước chờ Auth (mặc định supabase-auth)
#
# Viết cho bash trên Ubuntu 24.04, nhưng tránh tính năng bash 4+ để chạy thử được cả trên macOS.

DEPLOY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "$DEPLOY_DIR/.." && pwd)"
ENV_FILE="${PHIM_ENV_FILE:-$DEPLOY_DIR/.env}"
DB_CONTAINER="${DB_CONTAINER:-supabase-db}"
AUTH_CONTAINER="${AUTH_CONTAINER-supabase-auth}"

log() { printf '==> %s\n' "$*" >&2; }
warn() { printf 'CẢNH BÁO: %s\n' "$*" >&2; }
die() { printf 'LỖI: %s\n' "$*" >&2; exit 1; }

# Đọc một biến trong .env như văn bản (không chạy file .env như shell).
#   env_get KEY [giá trị mặc định]
# Lấy dòng KEY=... cuối cùng, bỏ ngoặc kép/đơn bao ngoài nếu có.
env_get() {
  local key="$1" default="${2-}" line value
  [[ -f "$ENV_FILE" ]] || die "Không thấy $ENV_FILE. Chạy scripts/generate-keys.sh trước."
  line="$(grep -E "^[[:space:]]*${key}=" "$ENV_FILE" | tail -n 1 || true)"
  if [[ -z "$line" ]]; then
    printf '%s' "$default"
    return 0
  fi
  value="${line#*=}"
  # bỏ khoảng trắng cuối dòng (kể cả \r nếu file sửa trên Windows)
  value="${value%"${value##*[![:space:]]}"}"
  if [[ ${#value} -ge 2 ]]; then
    case "$value" in
      \"*\") value="${value:1:${#value}-2}" ;;
      \'*\') value="${value:1:${#value}-2}" ;;
    esac
  fi
  if [[ -z "$value" ]]; then
    printf '%s' "$default"
  else
    printf '%s' "$value"
  fi
}

# Dừng nếu .env còn giá trị mẫu chưa sinh.
assert_env_ready() {
  [[ -f "$ENV_FILE" ]] || die "Không thấy $ENV_FILE. Chạy scripts/generate-keys.sh trước."
  if grep -qE '^[A-Z0-9_]+=.*__CHANGE_ME__' "$ENV_FILE"; then
    grep -E '^[A-Z0-9_]+=.*__CHANGE_ME__' "$ENV_FILE" | cut -d= -f1 | sed 's/^/  - /' >&2
    die "Các biến trên trong $ENV_FILE vẫn là giá trị mẫu. Chạy scripts/generate-keys.sh."
  fi
}

# docker compose của bộ triển khai này, chạy được từ bất kỳ thư mục nào.
compose() {
  docker compose --project-directory "$DEPLOY_DIR" -f "$DEPLOY_DIR/docker-compose.yml" \
    --env-file "$ENV_FILE" "$@"
}

require_cmd() {
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || die "Thiếu lệnh '$cmd'. Cài trên Ubuntu: sudo apt install $cmd"
  done
}

# psql trong container Postgres. Mật khẩu lấy từ biến PGPASSWORD của container.
#   db_psql <vai trò> [tham số psql...]
db_psql() {
  local role="$1"
  shift
  docker exec -i "$DB_CONTAINER" psql -X -q -v ON_ERROR_STOP=1 -h localhost -U "$role" -d postgres "$@"
}

# Chờ Postgres nhận kết nối (tối đa ~2 phút).
wait_for_db() {
  docker inspect "$DB_CONTAINER" >/dev/null 2>&1 \
    || die "Không thấy container $DB_CONTAINER. Khởi động trước: cd deploy && docker compose up -d"
  for _ in $(seq 1 60); do
    if docker exec "$DB_CONTAINER" pg_isready -q -h localhost -U postgres >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  die "Postgres ($DB_CONTAINER) không sẵn sàng sau 2 phút. Xem: docker compose logs db"
}

# Chờ Auth chạy xong migration của nó (bảng auth.*). Bỏ qua nếu AUTH_CONTAINER rỗng.
wait_for_auth() {
  local status
  [[ -n "$AUTH_CONTAINER" ]] || return 0
  docker inspect "$AUTH_CONTAINER" >/dev/null 2>&1 \
    || die "Không thấy container $AUTH_CONTAINER. Khởi động trước: cd deploy && docker compose up -d"
  for _ in $(seq 1 90); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$AUTH_CONTAINER" 2>/dev/null || true)"
    if [[ "$status" == "healthy" ]]; then
      return 0
    fi
    sleep 2
  done
  die "Auth ($AUTH_CONTAINER) chưa healthy sau 3 phút (trạng thái: ${status:-?}). Xem: docker compose logs auth"
}

# sha256 của file (Ubuntu: sha256sum, macOS: shasum)
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# Ngày YYYYMMDD (UTC) của N ngày trước (GNU date trên Ubuntu, BSD date trên macOS)
date_days_ago() {
  local days="$1" epoch
  epoch=$(( $(date -u +%s) - days * 86400 ))
  date -u -d "@$epoch" +%Y%m%d 2>/dev/null || date -u -r "$epoch" +%Y%m%d
}
