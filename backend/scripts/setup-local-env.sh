#!/usr/bin/env bash
# Tạo file biến môi trường CHỈ dùng khi chạy thử trên máy (không commit, đã có trong .gitignore):
#   supabase/functions/.env.local  cờ chạy thử của Edge Functions (mua giả, T-Kassa tự xác nhận)
# Chạy một lần trên máy mới: npm run setup:local   (chạy lại không ghi đè giá trị đã có)
set -euo pipefail

cd "$(dirname "$0")/.."
FN_ENV=supabase/functions/.env.local
umask 077

# giá trị của biến $2 trong file $1 (rỗng nếu chưa có)
read_var() {
  [ -f "$1" ] || return 0
  sed -n "s/^$2=//p" "$1" | tail -n 1
}

# thêm từng biến còn thiếu vào functions/.env.local, giữ nguyên các dòng đã có
add_fn_var() {
  if [ -z "$(read_var "$FN_ENV" "$1")" ]; then
    echo "$1=$2" >> "$FN_ENV"
    echo "Đã thêm $1 vào $FN_ENV"
  fi
}
[ -f "$FN_ENV" ] || echo "# CHỈ dùng khi chạy thử trên máy (npm run functions), KHÔNG commit, KHÔNG đặt trên máy chủ." > "$FN_ENV"
add_fn_var IAP_ALLOW_UNVERIFIED true
# T-Kassa: không gọi T-Bank, đơn được coi là đã trả ngay; terminal/mật khẩu là giá trị giả để thử tkassa-notify
add_fn_var TKASSA_DEV_AUTOCONFIRM true
add_fn_var TKASSA_API_URL https://rest-api-test.tinkoff.ru
add_fn_var TKASSA_TERMINAL_KEY LocalTestDEMO
add_fn_var TKASSA_PASSWORD local-test-password
# tạo đơn mới mặc định tạm dừng; "demo" chỉ nhận terminal DEMO / bộ giá trị chạy thử ở trên
add_fn_var TKASSA_CHECKOUT_ENABLED demo

echo "Xong. Chạy (lại): npm run functions"
