#!/usr/bin/env bash
# Chuẩn hóa video nguồn thành MP4 phát mượt trên điện thoại và cắt ảnh bìa cho từng tập.
#
#   bash scripts/prepare-videos.sh <thư_mục_nguồn> <thư_mục_ra> [tùy chọn]
#
# Thư mục nguồn: mỗi phim một thư mục con, tên thư mục = tên phim, viết đúng như cột title
# trong dramas.csv. Số tập lấy từ con số CUỐI CÙNG trong tên file: "1.mp4", "ep01.mov",
# "Серия 12.mp4", "Tập 3 (final).mkv" -> tập 3. Có thể thêm ảnh poster.jpg/png vào thư mục phim.
#
#   nguon/Тайная жена миллиардера/Серия 1.mp4        ra/Тайная жена миллиардера/ep-001.mp4
#   nguon/Тайная жена миллиардера/Серия 2.mp4   ->   ra/Тайная жена миллиардера/ep-001.jpg
#   nguon/Тайная жена миллиардера/poster.jpg         ra/Тайная жена миллиардера/ep-002.mp4 ...
#
# Kết quả: MP4 H.264 High + AAC 128k, khung 720x1280 (dọc) hoặc 1280x720 (--ngang), CRF 23 có
# giới hạn bitrate, tối đa 30 khung hình/giây, moov đặt đầu file (+faststart) để phát ngay khi
# đang tải; ảnh bìa JPG lấy ở giây thứ 1; poster.jpg 600x800.
# Chạy lại chỉ xử lý file mới hoặc file nguồn đã sửa. Bước tiếp theo: scripts/upload-videos.mjs.
#
# Tùy chọn:
#   --ngang          phim quay ngang (dramas.orientation = 1): ra 1280x720
#   --cat            cắt cho đầy khung thay vì thêm viền đen khi tỉ lệ video nguồn khác khung
#   --crf N          chất lượng, nhỏ hơn = đẹp hơn và nặng hơn (mặc định 23)
#   --maxrate R      bitrate video tối đa (mặc định 2500k)
#   --force          làm lại tất cả, kể cả file đã có
#
# Cần ffmpeg (có sẵn ffprobe). Trên macOS: brew install ffmpeg

set -u

SELF="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
usage() { # in phần chú thích đầu file
  awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$SELF"
  exit "${1:-1}"
}
# chạy qua "npm run videos:prepare -- ..." thì đường dẫn tính từ thư mục bạn đang đứng
if [ -n "${INIT_CWD:-}" ]; then cd "$INIT_CWD" || exit 1; fi

SRC=""
OUT=""
WIDTH=720
HEIGHT=1280
MODE="pad"
CRF=23
MAXRATE="2500k"
FORCE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --ngang|--landscape) WIDTH=1280; HEIGHT=720 ;;
    --doc|--portrait) WIDTH=720; HEIGHT=1280 ;;
    --cat|--crop) MODE="crop" ;;
    --crf) shift; CRF="${1:-}" ;;
    --maxrate) shift; MAXRATE="${1:-}" ;;
    --force) FORCE=1 ;;
    -h|--help) usage 0 ;;
    -*) echo "Không hiểu tùy chọn: $1" >&2; usage ;;
    *)
      if [ -z "$SRC" ]; then SRC="$1"
      elif [ -z "$OUT" ]; then OUT="$1"
      else echo "Thừa tham số: $1" >&2; usage
      fi ;;
  esac
  shift
done

[ -n "$SRC" ] && [ -n "$OUT" ] || usage
case "$CRF" in ''|*[!0-9]*) echo "--crf phải là số, ví dụ 23" >&2; exit 1 ;; esac
rate_re='^[0-9]+[kM]$'
if ! [[ "$MAXRATE" =~ $rate_re ]]; then echo "--maxrate phải có dạng 2500k hoặc 3M" >&2; exit 1; fi

for tool in ffmpeg ffprobe; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "Chưa có $tool. Cài trên macOS bằng lệnh:  brew install ffmpeg" >&2
    exit 1
  fi
done

if [ ! -d "$SRC" ]; then echo "Không thấy thư mục nguồn: $SRC" >&2; exit 1; fi
mkdir -p "$OUT" || exit 1
SRC=$(cd "$SRC" && pwd -P)
OUT=$(cd "$OUT" && pwd -P)
case "$OUT/" in
  "$SRC"/*) rmdir "$OUT" 2>/dev/null; echo "Thư mục ra không được nằm trong thư mục nguồn" >&2; exit 1 ;;
esac

# bufsize = 2 x maxrate: đủ mượt cho cảnh chuyển động mà vẫn giữ trần bitrate
RATE_NUM=${MAXRATE%[kM]}
RATE_UNIT=${MAXRATE#"$RATE_NUM"}
BUFSIZE="$((RATE_NUM * 2))$RATE_UNIT"

if [ "$MODE" = "crop" ]; then
  FIT="scale=${WIDTH}:${HEIGHT}:force_original_aspect_ratio=increase,crop=${WIDTH}:${HEIGHT}"
else
  FIT="scale=${WIDTH}:${HEIGHT}:force_original_aspect_ratio=decrease:force_divisible_by=2,pad=${WIDTH}:${HEIGHT}:(ow-iw)/2:(oh-ih)/2:color=black"
fi

probe() { # probe <file> <entries> [stream]
  if [ -n "${3:-}" ]; then
    ffprobe -v error -select_streams "$3" -show_entries "$2" -of default=nw=1:nk=1 "$1" </dev/null 2>/dev/null | head -n 1
  else
    ffprobe -v error -show_entries "$2" -of default=nw=1:nk=1 "$1" </dev/null 2>/dev/null | head -n 1
  fi
}

done_count=0
skip_count=0
fail_count=0
seen=""
failed=""

encode_episode() { # encode_episode <nguồn> <file mp4 ra> <file jpg ra>
  local src="$1" mp4="$2" jpg="$3"
  local tmp vf fps duration at
  tmp="$(dirname "$mp4")/.$(basename "$mp4" .mp4).part.mp4"

  # video 50/60 khung hình/giây giảm còn 30: nhẹ hơn mà điện thoại vẫn mượt
  vf="$FIT,setsar=1"
  fps=$(probe "$src" stream=avg_frame_rate v:0)
  if awk -v r="${fps:-0/1}" 'BEGIN { split(r, a, "/"); exit !(a[2] > 0 && a[1] / a[2] > 30.5) }'; then
    vf="$vf,fps=30"
  fi
  vf="$vf,format=yuv420p"

  # khung hình khóa mỗi 2 giây để tua nhanh; -map 0:a:0? = video không có tiếng vẫn chạy được
  if ! ffmpeg -hide_banner -nostdin -loglevel error -stats -y -i "$src" \
      -map 0:v:0 -map '0:a:0?' -map_metadata -1 -map_chapters -1 -sn -dn \
      -vf "$vf" \
      -c:v libx264 -profile:v high -level:v 4.0 -preset slow -crf "$CRF" \
      -maxrate "$MAXRATE" -bufsize "$BUFSIZE" \
      -force_key_frames 'expr:gte(t,n_forced*2)' \
      -c:a aac -b:a 128k -ac 2 -ar 48000 \
      -movflags +faststart \
      "$tmp"; then
    rm -f "$tmp"
    return 1
  fi
  mv -f "$tmp" "$mp4" || return 1

  # ảnh bìa ở giây thứ 1 (tập ngắn hơn 2 giây thì lấy khung đầu)
  duration=$(probe "$mp4" format=duration)
  at=1
  if awk -v d="${duration:-0}" 'BEGIN { exit !(d < 2) }'; then at=0; fi
  ffmpeg -hide_banner -nostdin -loglevel error -y -ss "$at" -i "$mp4" \
    -frames:v 1 -q:v 3 -update 1 "$jpg" || return 1
}

make_poster() { # make_poster <thư mục phim nguồn> <thư mục phim ra>
  local dir="$1" out="$2" f
  for f in "$dir"/poster.jpg "$dir"/poster.jpeg "$dir"/poster.png "$dir"/poster.webp \
           "$dir"/Poster.jpg "$dir"/Poster.jpeg "$dir"/Poster.png "$dir"/Poster.webp; do
    [ -f "$f" ] || continue
    if [ "$FORCE" = 0 ] && [ -f "$out/poster.jpg" ] && [ "$out/poster.jpg" -nt "$f" ]; then return 0; fi
    # poster dọc 3:4 cho trang chủ, cắt cho đầy khung
    if ffmpeg -hide_banner -nostdin -loglevel error -y -i "$f" \
        -vf "scale=600:800:force_original_aspect_ratio=increase,crop=600:800,setsar=1" \
        -frames:v 1 -q:v 3 -update 1 "$out/poster.jpg"; then
      echo "  poster: $out/poster.jpg"
    else
      echo "  LỖI poster: $f" >&2
    fi
    return 0
  done
}

ep_re='([0-9]+)[^0-9]*$'
posters_done=""

while IFS= read -r -d '' src; do
  drama_dir=$(dirname "$src")
  drama=$(basename "$drama_dir")
  name=$(basename "$src")
  base=${name%.*}

  if ! [[ "$base" =~ $ep_re ]]; then
    echo "Bỏ qua (tên file không có số tập): $src" >&2
    skip_count=$((skip_count + 1))
    continue
  fi
  ep=$((10#${BASH_REMATCH[1]}))
  if [ "$ep" -lt 1 ] || [ "$ep" -gt 9999 ]; then
    echo "Bỏ qua (số tập $ep không hợp lệ): $src" >&2
    skip_count=$((skip_count + 1))
    continue
  fi
  key="$drama|$ep"
  if printf '%s\n' "$seen" | grep -Fxq -- "$key"; then
    echo "LỖI: phim \"$drama\" có hai file cùng là tập $ep, bỏ qua: $src" >&2
    fail_count=$((fail_count + 1))
    failed="$failed\n  $src (trùng số tập)"
    continue
  fi
  seen="$seen
$key"

  out_dir="$OUT/$drama"
  mkdir -p "$out_dir" || exit 1
  if ! printf '%s\n' "$posters_done" | grep -Fxq -- "$drama_dir"; then
    make_poster "$drama_dir" "$out_dir"
    posters_done="$posters_done
$drama_dir"
  fi

  stem=$(printf 'ep-%03d' "$ep")
  mp4="$out_dir/$stem.mp4"
  jpg="$out_dir/$stem.jpg"
  if [ "$FORCE" = 0 ] && [ -f "$mp4" ] && [ -f "$jpg" ] && [ "$mp4" -nt "$src" ]; then
    skip_count=$((skip_count + 1))
    continue
  fi

  echo "[$drama] tập $ep <- $name"
  if encode_episode "$src" "$mp4" "$jpg"; then
    done_count=$((done_count + 1))
  else
    echo "LỖI khi xử lý: $src" >&2
    fail_count=$((fail_count + 1))
    failed="$failed\n  $src"
  fi
done < <(find "$SRC" -mindepth 1 -maxdepth 2 -type f ! -name '.*' \
           \( -iname '*.mp4' -o -iname '*.mov' -o -iname '*.m4v' -o -iname '*.mkv' -o -iname '*.webm' \
              -o -iname '*.avi' -o -iname '*.ts' -o -iname '*.mts' -o -iname '*.m2ts' -o -iname '*.flv' \
              -o -iname '*.wmv' -o -iname '*.3gp' \) -print0 | sort -z)

echo
echo "Xong: $done_count tập mới, $skip_count bỏ qua (đã có hoặc không có số tập), $fail_count lỗi."
echo "Thư mục kết quả: $OUT"
if [ "$fail_count" -gt 0 ]; then
  printf "File lỗi:%b\n" "$failed" >&2
  exit 1
fi
