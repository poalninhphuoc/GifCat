#!/usr/bin/env bash
# Tạo video sticker Telegram (WEBM VP9, cạnh dài 512px, <= 3s, <= 256KB, không tiếng).
# Dùng:  ./sticker.sh gif/ten.gif [...]     kết quả nằm trong ./sticker
#        MODE=cut ./sticker.sh ...          cắt 3 giây đầu (mặc định: tua nhanh cho vừa 3 giây)
#        START=9.7 LEN=6 ./sticker.sh ...   lấy đúng đoạn đã chọn (app dùng); dài quá 3s thì sticker tự tua cho vừa
#        SPEED=1.5                          đổi tốc độ phát (dùng cùng START)
#        MAXMB=5                            dung lượng tối đa của GIF tạo ra khi có OUT
#        CROP=rộng:cao:x:y                    cắt khung hình trước khi thu nhỏ
#        OUT=tên-mới                          lưu thành mục riêng: gif/tên-mới.gif + sticker/tên-mới.webm
# Nếu có mp4 cùng tên trong ./mp4 thì lấy từ mp4 cho nét hơn.
set -euo pipefail
base="$(cd "${GIFCAT_DIR:-$(dirname "$0")}" && pwd)"
cd "$base"
MODE="${MODE:-speed}"
LIMIT=$((256 * 1024))
command -v ffmpeg >/dev/null || { [ "${GIFCAT_LANG:-vi}" = en ] && echo "ffmpeg is missing: brew install ffmpeg" || echo "Thiếu ffmpeg: brew install ffmpeg"; exit 1; }
mkdir -p sticker
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Một file hỏng không được chặn các file còn lại
broken() {
  if [ "${GIFCAT_LANG:-vi}" = en ]; then echo "error $1: cannot read or convert this file"; else echo "lỗi   $1: không đọc hoặc chuyển được file này"; fi
}
for f in "$@"; do
  name="$(basename "${f%.*}")"; src="$f"; out="sticker/${OUT:-$name}.webm"
  [ -f "mp4/$name.mp4" ] && src="mp4/$name.mp4"
  dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$src") || { broken "$name"; continue; }
  # Giữ nhịp khung hình gốc (tối đa 30): ép 24 lên 30 thì bị lặp khung, nhìn giật
  fps=$(ffprobe -v error -select_streams v:0 -show_entries stream=avg_frame_rate -of csv=p=0 "$src" |
    awk -F/ '{ r = ($2 > 0 ? $1 / $2 : 30); if (r <= 0 || r > 30) r = 30; printf "%.3f", r }') || { broken "$name"; continue; }
  speed=1
  gifspeed=1
  cut=()
  if [ -n "${START:-}" ]; then
    cut=(-ss "$START" -t "${LEN:-2.95}")
    # GIF theo đúng tốc độ đã chọn; sticker phải tua thêm nếu vẫn dài quá 2.95s
    gifspeed="${SPEED:-1}"
    speed=$(awk -v l="${LEN:-2.95}" -v s="$gifspeed" 'BEGIN{ m = l / 2.95; printf "%.4f", (m > s ? m : s) }')
  elif [ "$MODE" != "cut" ]; then
    speed=$(awk -v d="$dur" 'BEGIN{ s = d / 2.95; printf "%.4f", (s > 1 ? s : 1) }')
  fi
  vf="${CROP:+crop=$CROP,}setpts=PTS/$speed,fps=$fps,scale=w='if(gte(iw,ih),512,-2)':h='if(gte(iw,ih),-2,512)':flags=lanczos,format=yuva420p"
  ok=""
  failed=""
  for kbps in 650 500 380 280 200 130 80; do
    ffmpeg -y -v error ${cut[@]+"${cut[@]}"} -i "$src" -t 2.95 -an -vf "$vf" -c:v libvpx-vp9 -b:v "${kbps}k" \
      -deadline good -cpu-used 2 -row-mt 1 -auto-alt-ref 0 "$tmp/out.webm" || { failed=1; break; }
    size=$(stat -f%z "$tmp/out.webm")
    if [ "$size" -le "$LIMIT" ]; then ok=1; break; fi
  done
  if [ -n "$failed" ]; then broken "$name"; continue; fi
  if [ -z "$ok" ]; then if [ "${GIFCAT_LANG:-vi}" = en ]; then echo "error $name: cannot compress below 256KB"; else echo "lỗi   $name: không nén được xuống 256KB"; fi; continue; fi
  if [ -n "${OUT:-}" ]; then
    mkdir -p gif
    # Đoạn dài thì GIF nặng: giảm dần fps/kích thước cho tới khi vừa mức tối đa, như mp42gif.sh
    for step in 15:480 12:480 10:360 8:320; do
      ffmpeg -y -v error ${cut[@]+"${cut[@]}"} -i "$src" \
        -vf "${CROP:+crop=$CROP,}setpts=PTS/$gifspeed,fps=${step%%:*},scale='min(${step##*:},iw)':-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
        -loop 0 "$tmp/out.gif" || { failed=1; break; }
      [ "$(stat -f%z "$tmp/out.gif")" -le $((${MAXMB:-5} * 1024 * 1024)) ] && break
    done
    if [ -n "$failed" ]; then broken "$name"; continue; fi
    mv -f "$tmp/out.gif" "gif/$OUT.gif"
  fi
  mv -f "$tmp/out.webm" "$out"
  echo "ok    $out ($((size / 1024))KB)"
done
