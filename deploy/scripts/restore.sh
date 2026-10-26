#!/usr/bin/env bash
# Khôi phục / kiểm tra bản sao lưu do backup.sh tạo.
#
#   scripts/restore.sh --check latest                 diễn tập: khôi phục thử vào database tạm rồi xoá,
#   scripts/restore.sh --check <file.dump>            KHÔNG đụng dữ liệu đang chạy (làm hằng tháng)
#   scripts/restore.sh <file.dump>                    khôi phục vào hệ thống MỚI (database chưa có bảng app)
#   scripts/restore.sh latest                         tải bản mới nhất trong bucket rồi khôi phục
#   scripts/restore.sh s3://<bucket>/<path>.dump      tải một bản cụ thể trong bucket
#
# Tuỳ chọn:
#   --check      chỉ kiểm tra (xem trên)
#   --yes        không hỏi xác nhận
#   --no-start   khôi phục xong không khởi động lại các dịch vụ
#
# Khôi phục thật chỉ chạy trên hệ thống mới dựng (docker compose up -d với DATA_DIR/db/data trống,
# CHƯA chạy apply-migrations.sh). Muốn khôi phục đè lên server đang chạy: dừng stack, đổi tên thư mục
# DATA_DIR/db/data (giữ làm bản dự phòng), khởi động lại cho Postgres/Auth tạo database mới, rồi chạy
# script này. Xem README, mục "Khôi phục".
#
# Cách làm (dữ liệu app = schema public + auth):
#   1. đọc danh sách migration có trong bản sao lưu, áp đúng các migration đó từ backend/supabase/migrations
#   2. nạp dữ liệu bảng public và auth (trừ auth.schema_migrations của Auth) trong một transaction,
#      tắt trigger/khoá ngoại khi nạp (session_replication_role = replica) như supabase CLI
#   3. áp tiếp các migration mới hơn bản sao lưu, khởi động lại dịch vụ
# Cấu trúc database chỉ được đổi qua migration; bảng tạo tay trong Studio sẽ không được khôi phục.

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  # in phần chú thích đầu file (từ dòng 2 tới dòng đầu tiên không bắt đầu bằng #)
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

check_only=false
assume_yes=false
start_after=true
source_arg=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) check_only=true; shift ;;
    --yes) assume_yes=true; shift ;;
    --no-start) start_after=false; shift ;;
    -h|--help) usage 0 ;;
    -*) printf 'Tham số lạ: %s\n\n' "$1" >&2; usage 1 ;;
    *) [[ -z "$source_arg" ]] || usage 1; source_arg="$1"; shift ;;
  esac
done
[[ -n "$source_arg" ]] || usage 1

require_cmd docker
assert_env_ready
data_dir="$(env_get DATA_DIR)"
[[ "$data_dir" == /* ]] || die "DATA_DIR trong $ENV_FILE phải là đường dẫn tuyệt đối"
restore_dir="$data_dir/backups/restore"

inner="/tmp/phim-restore-$$.dump"
inner_list="/tmp/phim-restore-$$.list"
s3cfg=""
cleanup() {
  docker exec "$DB_CONTAINER" rm -f "$inner" "$inner_list" >/dev/null 2>&1 || true
  [[ -z "$s3cfg" ]] || rm -f "$s3cfg"
}
trap cleanup EXIT

# ---------------------------------------------------------------- lấy file

s3() { s3cmd -c "$s3cfg" --no-progress "$@"; }

file=""
case "$source_arg" in
  latest|s3://*)
    require_cmd s3cmd
    bucket="$(env_get BACKUP_S3_BUCKET)"
    prefix="$(env_get BACKUP_S3_PREFIX postgres)"
    prefix="${prefix#/}"
    prefix="${prefix%/}"
    endpoint="$(env_get BACKUP_S3_ENDPOINT storage.yandexcloud.net)"
    access_key="$(env_get BACKUP_S3_ACCESS_KEY_ID)"
    secret_key="$(env_get BACKUP_S3_SECRET_ACCESS_KEY)"
    [[ -n "$bucket" && -n "$access_key" && -n "$secret_key" ]] \
      || die "Cần BACKUP_S3_BUCKET, BACKUP_S3_ACCESS_KEY_ID, BACKUP_S3_SECRET_ACCESS_KEY trong $ENV_FILE"
    s3cfg="$(mktemp)"
    chmod 600 "$s3cfg"
    cat > "$s3cfg" <<EOF
[default]
access_key = $access_key
secret_key = $secret_key
bucket_location = $(env_get BACKUP_S3_REGION ru-central1)
host_base = $endpoint
host_bucket = %(bucket)s.$endpoint
use_https = True
EOF
    if [[ "$source_arg" == latest ]]; then
      dest="s3://$bucket/${prefix:+$prefix/}"
      listing="$(s3 ls "$dest")" || die "Không đọc được $dest (sai khoá, tên bucket hoặc quyền?)"
      latest_name="$(printf '%s\n' "$listing" | awk '{print $NF}' | sed 's#.*/##' \
        | grep -E '^phim-ngan-ai_[0-9]{8}T[0-9]{6}Z(_[A-Za-z0-9_-]+)?\.dump$' | LC_ALL=C sort | tail -n 1 || true)"
      [[ -n "$latest_name" ]] || die "Không có bản sao lưu nào ở $dest"
      url="$dest$latest_name"
    else
      url="$source_arg"
    fi
    mkdir -p "$restore_dir"
    chmod 700 "$restore_dir"
    file="$restore_dir/$(basename "$url")"
    log "Tải $url"
    s3 get --force "$url" "$file" >/dev/null
    if s3 get --force "$url.sha256" "$file.sha256" >/dev/null 2>&1; then :; else rm -f "$file.sha256"; fi
    ;;
  *)
    file="$source_arg"
    [[ -f "$file" ]] || die "Không thấy file $file"
    ;;
esac

if [[ -f "$file.sha256" ]]; then
  expected="$(cut -d' ' -f1 < "$file.sha256")"
  [[ "$(sha256_of "$file")" == "$expected" ]] || die "Sai sha256: file $file bị hỏng hoặc không trọn vẹn"
  log "sha256 khớp."
else
  warn "Không có $file.sha256, bỏ qua bước kiểm tra sha256."
fi

wait_for_db
docker cp "$file" "$DB_CONTAINER:$inner" >/dev/null
docker exec "$DB_CONTAINER" pg_restore --list "$inner" > /dev/null || die "pg_restore không đọc được $file"

# ---------------------------------------------------------------- --check

if [[ "$check_only" == true ]]; then
  check_db="phim_restore_check"
  log "Khôi phục thử vào database tạm $check_db (dữ liệu đang chạy không bị đụng tới)..."
  db_psql supabase_admin -c "set client_min_messages = warning" \
    -c "drop database if exists $check_db" -c "create database $check_db"
  errors="$(mktemp)"
  set +e
  docker exec "$DB_CONTAINER" pg_restore -h localhost -U supabase_admin -d "$check_db" "$inner" 2> "$errors"
  set -e
  # Lỗi thường gặp và vô hại: extension/schema nội bộ của Supabase đã có sẵn trong database mới.
  n_errors="$(grep -c '^pg_restore: error' "$errors" || true)"
  log "Số dòng dữ liệu trong bản sao lưu:"
  docker exec -i "$DB_CONTAINER" psql -X -q -h localhost -U supabase_admin -d "$check_db" -v ON_ERROR_STOP=1 <<'SQL'
\pset footer off
select n.nspname || '.' || c.relname as "bảng",
       (xpath('/row/c/text()', query_to_xml(format('select count(*) as c from %I.%I', n.nspname, c.relname), false, true, '')))[1]::text::bigint as "số dòng"
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where c.relkind in ('r', 'p') and (n.nspname = 'public' or (n.nspname = 'auth' and c.relname in ('users', 'identities', 'sessions')))
order by 1;
SQL
  db_psql supabase_admin -c "drop database $check_db"
  if [[ "$n_errors" -gt 0 ]]; then
    warn "pg_restore báo $n_errors lỗi (thường là đối tượng nội bộ của Supabase đã có sẵn). 5 lỗi đầu:"
    grep '^pg_restore: error' "$errors" | head -n 5 >&2 || true
  fi
  rm -f "$errors"
  log "Bản sao lưu đọc được. Kiểm tra: số người dùng (auth.users) và số phim/tập phải khớp thực tế."
  exit 0
fi

# ---------------------------------------------------------------- khôi phục thật

migrations_dir="$REPO_DIR/backend/supabase/migrations"
backup_versions="$(docker exec "$DB_CONTAINER" pg_restore --data-only -n supabase_migrations -t schema_migrations -f - "$inner" \
  | awk -F'\t' '/^COPY supabase_migrations\.schema_migrations /{copy=1; next} /^\\\.$/{copy=0} copy && $1 ~ /^[0-9]+$/ {print $1}' \
  | LC_ALL=C sort)"
[[ -n "$backup_versions" ]] || die "Bản sao lưu không có lịch sử migration (supabase_migrations.schema_migrations)."
last_version="$(printf '%s\n' "$backup_versions" | tail -n 1)"

repo_versions="$(find "$migrations_dir" -maxdepth 1 -type f -name '*.sql' -exec basename {} \; \
  | sed -nE 's/^([0-9]+)_.*\.sql$/\1/p' | LC_ALL=C sort)"
for v in $backup_versions; do
  printf '%s\n' "$repo_versions" | grep -qx "$v" \
    || die "Bản sao lưu có migration $v nhưng thư mục $migrations_dir không có: lấy mã nguồn mới hơn (git pull) rồi chạy lại."
done
for v in $repo_versions; do
  [[ ! "$v" > "$last_version" ]] || continue
  printf '%s\n' "$backup_versions" | grep -qx "$v" \
    || die "Migration $v có trong mã nguồn nhưng không có trong bản sao lưu dù cũ hơn $last_version: lịch sử không khớp."
done

wait_for_auth
public_tables="$(db_psql postgres -At -c "select count(*) from pg_tables where schemaname = 'public'")"
auth_users="$(db_psql postgres -At -c "select count(*) from auth.users")"
if [[ "$public_tables" != "0" || "$auth_users" != "0" ]]; then
  die "Database hiện tại đã có dữ liệu ($public_tables bảng public, $auth_users người dùng). Chỉ khôi phục vào hệ thống mới: xem README, mục \"Khôi phục\"."
fi

cat >&2 <<EOF

Sẽ khôi phục:  $file
  migration trong bản sao lưu: $(printf '%s\n' "$backup_versions" | wc -l | tr -d ' ') (mới nhất $last_version)
  vào database:  $DB_CONTAINER (hiện chưa có dữ liệu app)
Trong lúc khôi phục, API (Kong/Caddy), Auth, Edge Functions bị dừng.
EOF
if [[ "$assume_yes" != true ]]; then
  [[ -t 0 ]] || die "Chạy không tương tác: thêm --yes để xác nhận."
  printf 'Gõ KHOI PHUC để tiếp tục: ' >&2
  read -r answer
  [[ "$answer" == "KHOI PHUC" ]] || die "Đã huỷ."
fi

log "Dừng các dịch vụ ghi vào database..."
compose stop caddy kong functions auth rest studio meta >/dev/null 2>&1 || true

log "Áp migration tới $last_version (đúng như lúc sao lưu)..."
AUTH_CONTAINER="" "$SCRIPT_DIR/apply-migrations.sh" --dir "$migrations_dir" --until "$last_version"

log "Nạp dữ liệu public + auth..."
docker exec "$DB_CONTAINER" pg_restore --list "$inner" \
  | grep -E '^[0-9]+; [0-9]+ [0-9]+ (TABLE DATA|SEQUENCE SET) (public|auth) ' \
  | grep -vE ' TABLE DATA auth schema_migrations ' \
  | docker exec -i "$DB_CONTAINER" sh -c "cat > '$inner_list'"
{
  printf '%s\n' "begin;" "set client_min_messages = warning;" "set session_replication_role = replica;"
  # xoá dòng do migration tự thêm (cài đặt, gói xu...) và dữ liệu Auth của hệ thống mới
  cat <<'SQL'
do $$
declare r record;
begin
  for r in select format('%I.%I', schemaname, tablename) as t from pg_tables
           where schemaname = 'public' or (schemaname = 'auth' and tablename <> 'schema_migrations')
  loop
    execute 'truncate ' || r.t || ' cascade';
  end loop;
end $$;
SQL
  docker exec "$DB_CONTAINER" pg_restore --data-only -L "$inner_list" -f - "$inner"
  printf '%s\n' "set session_replication_role = origin;" "commit;"
} | db_psql supabase_admin > /dev/null

log "Áp các migration mới hơn bản sao lưu (nếu có)..."
AUTH_CONTAINER="" "$SCRIPT_DIR/apply-migrations.sh" --dir "$migrations_dir"

db_psql postgres -At -F ' | ' -c "
  select 'người dùng', count(*) from auth.users
  union all select 'phim', count(*) from public.dramas
  union all select 'tập', count(*) from public.episodes" >&2 || true

if [[ "$start_after" == true ]]; then
  log "Khởi động lại toàn bộ dịch vụ..."
  compose up -d
else
  log "--no-start: các dịch vụ đang dừng. Khởi động: cd $DEPLOY_DIR && docker compose up -d"
fi
log "Khôi phục xong. Thử đăng nhập app và xem số xu / VIP của một tài khoản quen."
