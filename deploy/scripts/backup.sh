#!/usr/bin/env bash
# Sao lưu Postgres: pg_dump toàn bộ database "postgres" -> DATA_DIR/backups -> Yandex Object Storage
# (s3cmd) -> xoá bản cũ. Hệ thống chạy hằng ngày qua systemd timer (deploy/systemd).
#
#   scripts/backup.sh                     sao lưu + tải lên bucket
#   scripts/backup.sh --local-only        chỉ lưu trên VM (ví dụ trước khi cập nhật)
#   scripts/backup.sh --tag truoc-update  thêm nhãn vào tên file
#
# Tuỳ chọn:
#   --local-only   không tải lên bucket
#   --tag TAG      nhãn (chữ Latinh, số, - _) gắn vào tên file
#   --no-prune     không xoá bản cũ
#
# File: phim-ngan-ai_<UTC yyyymmddThhmmssZ>[_tag].dump, định dạng custom của pg_dump, đã nén
# (zlib, cùng thuật toán với gzip) nên không gzip thêm; kèm file .sha256.
# Định dạng custom cho phép restore.sh khôi phục chọn lọc (dữ liệu public + auth).
# Dump bằng vai trò supabase_admin (superuser) để lấy đủ mọi schema, kể cả auth.
# Biến cấu hình: BACKUP_* trong deploy/.env.

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

usage() {
  # in phần chú thích đầu file (từ dòng 2 tới dòng đầu tiên không bắt đầu bằng #)
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

local_only=false
tag=""
prune=true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --local-only) local_only=true; shift ;;
    --tag) tag="${2:?thiếu giá trị cho --tag}"; shift 2 ;;
    --no-prune) prune=false; shift ;;
    -h|--help) usage 0 ;;
    *) printf 'Tham số lạ: %s\n\n' "$1" >&2; usage 1 ;;
  esac
done

[[ -z "$tag" || "$tag" =~ ^[A-Za-z0-9_-]+$ ]] || die "--tag chỉ được có chữ Latinh, số, - và _"
require_cmd docker
assert_env_ready

data_dir="$(env_get DATA_DIR)"
[[ "$data_dir" == /* ]] || die "DATA_DIR trong $ENV_FILE phải là đường dẫn tuyệt đối"
backup_dir="$data_dir/backups"
local_keep="$(env_get BACKUP_LOCAL_KEEP_DAYS 7)"
remote_keep="$(env_get BACKUP_REMOTE_KEEP_DAYS 30)"
bucket="$(env_get BACKUP_S3_BUCKET)"
prefix="$(env_get BACKUP_S3_PREFIX postgres)"
prefix="${prefix#/}"
prefix="${prefix%/}"
endpoint="$(env_get BACKUP_S3_ENDPOINT storage.yandexcloud.net)"
region="$(env_get BACKUP_S3_REGION ru-central1)"
access_key="$(env_get BACKUP_S3_ACCESS_KEY_ID)"
secret_key="$(env_get BACKUP_S3_SECRET_ACCESS_KEY)"
[[ "$local_keep" =~ ^[0-9]+$ ]] || die "BACKUP_LOCAL_KEEP_DAYS phải là số"
[[ "$remote_keep" =~ ^[0-9]+$ ]] || die "BACKUP_REMOTE_KEEP_DAYS phải là số"

upload=false
if [[ "$local_only" != true ]]; then
  if [[ -n "$bucket" && -n "$access_key" && -n "$secret_key" ]]; then
    upload=true
    require_cmd s3cmd
  fi
fi

mkdir -p "$backup_dir"
chmod 700 "$backup_dir"

# một lần sao lưu tại một thời điểm (flock có sẵn trên Ubuntu)
if command -v flock >/dev/null 2>&1; then
  exec 9>"$backup_dir/.backup.lock"
  flock -n 9 || die "Đang có một lần sao lưu khác chạy."
fi

wait_for_db

ts="$(date -u +%Y%m%dT%H%M%SZ)"
name="phim-ngan-ai_${ts}${tag:+_$tag}.dump"
inner="/tmp/$name"
part="$backup_dir/$name.part"
final="$backup_dir/$name"

s3cfg=""
cleanup() {
  docker exec "$DB_CONTAINER" rm -f "$inner" >/dev/null 2>&1 || true
  rm -f "$part"
  [[ -z "$s3cfg" ]] || rm -f "$s3cfg"
}
trap cleanup EXIT

log "pg_dump -> $final"
# ghi file bên trong container rồi chép ra: file có mục lục đầy đủ để khôi phục chọn lọc
docker exec "$DB_CONTAINER" pg_dump -h localhost -U supabase_admin -d postgres \
  --format=custom --compress=6 --file="$inner"
docker cp "$DB_CONTAINER:$inner" "$part" >/dev/null
docker exec "$DB_CONTAINER" rm -f "$inner"

# kiểm tra file đọc được và có dữ liệu app
toc="$(docker exec -i "$DB_CONTAINER" pg_restore --list < "$part")" || die "pg_restore không đọc được file vừa tạo"
tables="$(printf '%s\n' "$toc" | grep -c ' TABLE DATA public ' || true)"
users="$(printf '%s\n' "$toc" | grep -c ' TABLE DATA auth users ' || true)"
[[ "$users" -ge 1 ]] || die "Bản sao lưu không có dữ liệu auth.users: có gì đó sai."
[[ "$tables" -ge 1 ]] || warn "Bản sao lưu không có bảng nào trong schema public (chưa chạy migration?)"

mv "$part" "$final"
chmod 600 "$final"
printf '%s  %s\n' "$(sha256_of "$final")" "$name" > "$final.sha256"
log "Đã lưu $(du -h "$final" | cut -f1) ($tables bảng public)."

# ---------------------------------------------------------------- tải lên

s3() { s3cmd -c "$s3cfg" --no-progress "$@"; }

if [[ "$upload" == true ]]; then
  s3cfg="$(mktemp)"
  chmod 600 "$s3cfg"
  # Cấu hình theo https://yandex.cloud/ru/docs/storage/tools/s3cmd (khoá không lộ qua danh sách tiến trình)
  cat > "$s3cfg" <<EOF
[default]
access_key = $access_key
secret_key = $secret_key
bucket_location = $region
host_base = $endpoint
host_bucket = %(bucket)s.$endpoint
use_https = True
EOF
  dest="s3://$bucket/${prefix:+$prefix/}"
  log "Tải lên $dest$name"
  s3 put "$final" "$dest$name" >/dev/null
  s3 put "$final.sha256" "$dest$name.sha256" >/dev/null
  log "Đã tải lên."
fi

# ---------------------------------------------------------------- xoá bản cũ

# In tên cần xoá: file cũ hơn $2 ngày (theo ngày trong tên file), luôn giữ 3 bản mới nhất.
#   select_old <danh sách tên, mỗi dòng một tên> <số ngày>
select_old() {
  local names="$1" days="$2" cutoff total idx=0 n d
  cutoff="$(date_days_ago "$days")"
  names="$(printf '%s\n' "$names" | grep -E '^phim-ngan-ai_[0-9]{8}T[0-9]{6}Z(_[A-Za-z0-9_-]+)?\.dump$' | LC_ALL=C sort || true)"
  [[ -n "$names" ]] || return 0
  total="$(printf '%s\n' "$names" | wc -l | tr -d ' ')"
  while IFS= read -r n; do
    idx=$((idx + 1))
    [[ $idx -le $((total - 3)) ]] || break
    d="${n#phim-ngan-ai_}"
    d="${d:0:8}"
    [[ "$d" < "$cutoff" ]] && printf '%s\n' "$n"
  done <<< "$names"
  return 0
}

if [[ "$prune" == true ]]; then
  if [[ "$local_keep" -gt 0 ]]; then
    old="$(select_old "$(cd "$backup_dir" && ls -1)" "$local_keep")"
    while IFS= read -r n; do
      [[ -n "$n" ]] || continue
      rm -f "$backup_dir/$n" "$backup_dir/$n.sha256"
      log "Xoá bản cũ trên VM: $n"
    done <<< "$old"
  fi
  if [[ "$upload" == true && "$remote_keep" -gt 0 ]]; then
    remote="$(s3 ls "$dest" | awk '{print $NF}' | sed 's#.*/##')"
    old="$(select_old "$remote" "$remote_keep")"
    while IFS= read -r n; do
      [[ -n "$n" ]] || continue
      s3 del "$dest$n" "$dest$n.sha256" >/dev/null
      log "Xoá bản cũ trên bucket: $n"
    done <<< "$old"
  fi
fi

if [[ "$local_only" != true && "$upload" != true ]]; then
  die "Chưa cấu hình BACKUP_S3_BUCKET / BACKUP_S3_ACCESS_KEY_ID / BACKUP_S3_SECRET_ACCESS_KEY: bản sao lưu chỉ nằm trên VM ($final). Mất VM là mất dữ liệu."
fi
log "Xong."
