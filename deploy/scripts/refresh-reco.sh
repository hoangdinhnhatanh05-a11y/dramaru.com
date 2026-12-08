#!/usr/bin/env bash
# Tính lại bảng điểm của danh sách chung (trending/top) và co-watch của gợi ý.
# Các RPC tự tính lại khi bản cũ quá hạn (10 phút / 6 giờ); chạy script này định kỳ
# (dramaru-reco-refresh.timer, mỗi giờ) để không request nào của người xem phải chờ tính lại.
#
#   scripts/refresh-reco.sh
#
# Xem docs/recommendations.md, mục «Danh sách chung» và «Co-watch, đa dạng, khám phá».

set -euo pipefail
# shellcheck source=lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

case "${1:-}" in
  -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
  "") ;;
  *) printf 'Tham số lạ: %s\n' "$1" >&2; exit 1 ;;
esac

wait_for_db
log "Tính lại drama_rank_stats, drama_cowatch và dọn reco_impressions cũ"
db_psql postgres -c 'select public.refresh_drama_rank_stats(); select public.refresh_drama_cowatch(); select public.prune_reco_impressions();' >/dev/null
log "Xong"
