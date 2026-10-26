#!/usr/bin/env bash
# Áp dụng backend/supabase/migrations/*.sql lên Postgres của server, theo thứ tự tên file.
#
#   scripts/apply-migrations.sh              áp mọi migration chưa chạy
#   scripts/apply-migrations.sh --dry-run    chỉ liệt kê, không chạy gì
#
# Tuỳ chọn:
#   --dir DIR          thư mục migration (mặc định backend/supabase/migrations)
#   --until VERSION    chỉ áp tới phiên bản này (restore.sh dùng)
#   --dry-run          chỉ in danh sách
#
# Sổ ghi chép dùng đúng bảng của supabase CLI: supabase_migrations.schema_migrations
# (version, name, statements), nên "supabase migration list --db-url ..." đọc được và chạy lại
# script này là an toàn: phiên bản đã có trong bảng thì bỏ qua.
# Mỗi migration chạy trong MỘT transaction cùng với dòng ghi sổ: lỗi thì không có gì thay đổi.
# Vì vậy đừng viết BEGIN/COMMIT hay CREATE INDEX CONCURRENTLY trong file migration.
# Chạy với vai trò postgres (giống supabase CLI), nên bảng/hàm thuộc postgres như trên máy dev.
# Khoá advisory chặn hai lần chạy song song.

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  # in phần chú thích đầu file (từ dòng 2 tới dòng đầu tiên không bắt đầu bằng #)
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

dir="$REPO_DIR/backend/supabase/migrations"
until_version=""
dry_run=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir) dir="${2:?thiếu giá trị cho --dir}"; shift 2 ;;
    --until) until_version="${2:?thiếu giá trị cho --until}"; shift 2 ;;
    --dry-run) dry_run=true; shift ;;
    -h|--help) usage 0 ;;
    *) printf 'Tham số lạ: %s\n\n' "$1" >&2; usage 1 ;;
  esac
done

[[ -d "$dir" ]] || die "Không thấy thư mục migration: $dir"
[[ -z "$until_version" || "$until_version" =~ ^[0-9]+$ ]] || die "--until phải là số phiên bản, ví dụ 20261023010000"
require_cmd docker

wait_for_db
wait_for_auth

# Danh sách file theo thứ tự tên (LC_ALL=C: so sánh từng byte, giống supabase CLI)
files="$(find "$dir" -maxdepth 1 -type f -name '*.sql' | LC_ALL=C sort)"
[[ -n "$files" ]] || die "Không có file .sql trong $dir"

# Phiên bản đã áp (dòng trống nếu bảng chưa có)
applied="$(db_psql postgres -At -c "
  select version from supabase_migrations.schema_migrations
  where to_regclass('supabase_migrations.schema_migrations') is not null
  order by version" 2>/dev/null || true)"

script="$(mktemp)"
trap 'rm -f "$script"' EXIT

lock_key="hashtext('phim-ngan-ai:migrations')"
{
  printf '%s\n' '\set ON_ERROR_STOP on' "set client_min_messages = warning;"
  printf 'select pg_advisory_lock(%s) \\gset lock_\n' "$lock_key"
  printf '%s\n' \
    "create schema if not exists supabase_migrations;" \
    "create table if not exists supabase_migrations.schema_migrations (version text not null primary key, statements text[], name text);"
} > "$script"

pending=0
seen=" "
while IFS= read -r file; do
  base="$(basename "$file")"
  if [[ ! "$base" =~ ^([0-9]+)_(.+)\.sql$ ]]; then
    warn "Bỏ qua $base: tên phải dạng <số phiên bản>_<tên>.sql"
    continue
  fi
  version="${BASH_REMATCH[1]}"
  name="${BASH_REMATCH[2]}"
  case "$seen" in
    *" $version "*) die "Hai file trùng phiên bản $version trong $dir" ;;
  esac
  seen="$seen$version "
  # so sánh số phiên bản dạng chuỗi số cùng độ dài như CLI (14 chữ số)
  if [[ -n "$until_version" && "$version" > "$until_version" ]]; then
    continue
  fi
  [[ "$name" =~ ^[A-Za-z0-9_.-]+$ ]] || die "Tên migration chỉ được có chữ Latinh, số, _ . -: $base"

  if printf '%s\n' "$applied" | grep -qx "$version"; then
    printf '  = %s (đã áp)\n' "$base" >&2
    continue
  fi
  pending=$((pending + 1))
  printf '  + %s\n' "$base" >&2

  # chuỗi đô-la ngẫu nhiên để chép nguyên văn nội dung file vào cột statements
  tag="\$mig_$(openssl rand -hex 8 2>/dev/null || date +%s%N)\$"
  if grep -qF "$tag" "$file"; then
    die "Không tạo được chuỗi trích dẫn cho $base, chạy lại."
  fi
  {
    # kiểm tra lại trong transaction phòng khi có người chạy song song
    printf "select exists (select 1 from supabase_migrations.schema_migrations where version = '%s') as already \\\\gset\n" "$version"
    printf '\\if :already\n'
    printf "\\\\echo '  = %s (vừa được áp bởi tiến trình khác)'\n" "$base"
    printf '\\else\n'
    printf "\\\\echo '  ... %s'\n" "$base"
    printf 'begin;\n'
    cat "$file"
    printf '\n;\n'
    printf "insert into supabase_migrations.schema_migrations (version, name, statements) values ('%s', '%s', array[%s" "$version" "$name" "$tag"
    cat "$file"
    printf '%s]);\n' "$tag"
    printf 'commit;\n'
    printf '\\endif\n'
  } >> "$script"
done <<< "$files"

if [[ $pending -eq 0 ]]; then
  log "Không có migration mới."
  exit 0
fi
if [[ "$dry_run" == true ]]; then
  log "$pending migration sẽ được áp (--dry-run: chưa chạy gì)."
  exit 0
fi

{
  printf 'select pg_advisory_unlock(%s) \\gset unlock_\n' "$lock_key"
  # PostgREST đọc lại cấu trúc database (bảng/hàm mới có ngay trên API)
  printf "notify pgrst, 'reload schema';\n"
} >> "$script"

log "Áp $pending migration..."
if ! db_psql postgres < "$script"; then
  die "Migration lỗi (transaction của file lỗi đã được huỷ, các file trước đó vẫn giữ). Sửa rồi chạy lại."
fi
log "Xong."
