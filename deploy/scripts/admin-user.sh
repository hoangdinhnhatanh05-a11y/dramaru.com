#!/usr/bin/env bash
# Tạo / đổi mật khẩu / thu hồi tài khoản quản trị đăng nhập /admin/ bằng login + mật khẩu
# (migration 20261210000300_admin_password_login.sql). Chạy trên server, trong deploy/:
#
#   scripts/admin-user.sh admin             tạo tài khoản "admin" hoặc đặt mật khẩu mới, cấp quyền
#   scripts/admin-user.sh admin --remove    thu hồi quyền quản trị (tài khoản vẫn còn, không vào được /admin/)
#
# Mật khẩu được hỏi hai lần, không hiện trên màn hình, không nằm trong lịch sử shell hay dòng lệnh
# của tiến trình. Login "admin" ứng với địa chỉ nội bộ admin@admin.dramaru.com trong Auth
# (không cần hộp thư, không gửi thư nào; trang /admin/ tự ghép, xem web/src/assets/js/admin-login.js).
#
# Gọi Auth admin API qua Kong ở 127.0.0.1:${KONG_HTTP_PORT:-8000} bằng SERVICE_ROLE_KEY trong .env;
# ghi bảng public.admin_users qua psql trong container Postgres.

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

ADMIN_EMAIL_DOMAIN="admin.dramaru.com"
MIN_PASSWORD=8

usage() {
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
  exit "${1:-0}"
}

username="${1:-}"
action="${2:-set}"
case "$username" in -h|--help|"") usage 1 ;; esac
case "$action" in set|--remove) ;; *) usage 1 ;; esac
username="$(printf '%s' "$username" | tr '[:upper:]' '[:lower:]')"
[[ "$username" =~ ^[a-z0-9][a-z0-9._-]{1,31}$ ]] \
  || die "Login chỉ gồm chữ Latin thường, số, '.', '_' hoặc '-' (2–32 ký tự): $username"
email="$username@$ADMIN_EMAIL_DOMAIN"

assert_env_ready
key="$(env_get SERVICE_ROLE_KEY)"
[[ -n "$key" ]] || die "Thiếu SERVICE_ROLE_KEY trong $ENV_FILE"
api="http://127.0.0.1:$(env_get KONG_HTTP_PORT 8000)/auth/v1/admin/users"

psql_db() { docker exec -i "$DB_CONTAINER" psql -U postgres -v ON_ERROR_STOP=1 -At "$@"; }

user_id="$(psql_db -v email="$email" <<'SQL'
select id from auth.users where lower(email) = lower(:'email') limit 1;
SQL
)"

if [[ "$action" == "--remove" ]]; then
  [[ -n "$user_id" ]] || { log "Không có tài khoản $username: không có gì để thu hồi."; exit 0; }
  psql_db -v uid="$user_id" <<'SQL' >/dev/null
delete from public.admin_users where user_id = :'uid'::uuid;
SQL
  log "Đã thu hồi quyền quản trị của $username."
  exit 0
fi

read -rsp "Mật khẩu cho $username: " password; echo >&2
read -rsp "Nhập lại mật khẩu: " again; echo >&2
[[ "$password" == "$again" ]] || die "Hai lần nhập không khớp."
[[ ${#password} -ge $MIN_PASSWORD ]] || die "Mật khẩu cần ít nhất $MIN_PASSWORD ký tự."
[[ "$password" != *[[:cntrl:]]* ]] || die "Mật khẩu có ký tự điều khiển."
[[ ${#password} -ge 12 ]] || warn "Mật khẩu ngắn hơn 12 ký tự: /admin/ chỉ được bảo vệ bằng mật khẩu này."

out="$(mktemp)"
trap 'rm -f "$out"' EXIT
# auth_api METHOD URL  (thân JSON qua stdin: mật khẩu không xuất hiện trong danh sách tiến trình)
auth_api() {
  local status
  status="$(curl -sS -o "$out" -w '%{http_code}' -X "$1" "$2" \
    -H "apikey: $key" -H "Authorization: Bearer $key" -H 'Content-Type: application/json' --data-binary @-)"
  [[ "$status" == 200 || "$status" == 201 ]] \
    || die "Auth trả về HTTP $status: $(grep -oE '"(msg|message|error_code)":"[^"]*"' "$out" | tr '\n' ' ')"
}

# 1) app_metadata.admin_password trước: trigger only_demo_passwords chỉ giữ mật khẩu của tài khoản có
#    cờ này (migration 20261210000300). 2) mật khẩu trong một lệnh cập nhật riêng.
meta='"email_confirm":true,"app_metadata":{"admin_panel":true,"admin_password":true}'
created=false
if [[ -z "$user_id" ]]; then
  printf '{"email":"%s",%s}' "$email" "$meta" | auth_api POST "$api"
  user_id="$(grep -oE '"id":"[0-9a-f-]{36}"' "$out" | head -n 1 | cut -d'"' -f4)"
  created=true
else
  printf '{%s}' "$meta" | auth_api PUT "$api/$user_id"
fi
[[ -n "$user_id" ]] || die "Không đọc được id tài khoản từ Auth."

# JSON an toàn cho mọi ký tự in được: thoát \ và "
json_password="${password//\\/\\\\}"
json_password="${json_password//\"/\\\"}"
unset password again
printf '{"password":"%s"}' "$json_password" | auth_api PUT "$api/$user_id"
unset json_password

has_password="$(psql_db -v uid="$user_id" <<'SQL'
select coalesce(encrypted_password, '') <> '' from auth.users where id = :'uid'::uuid;
SQL
)"
[[ "$has_password" == t ]] || die "Auth đã nhận mật khẩu nhưng database không giữ (trigger only_demo_passwords): đã áp migration 20261210000300 chưa?"

psql_db -v uid="$user_id" <<'SQL' >/dev/null
insert into public.admin_users(user_id) values (:'uid'::uuid) on conflict do nothing;
SQL
if [[ "$created" == true ]]; then
  log "Đã tạo tài khoản quản trị $username. Đăng nhập ở /admin/ bằng login và mật khẩu vừa đặt."
else
  log "Đã đặt mật khẩu mới và cấp quyền quản trị cho $username."
fi
