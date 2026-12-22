#!/usr/bin/env bash
# Chuyển mọi mp4 trong ./mp4 thành gif trong ./gif, bỏ qua file đã có.
# Tự giảm fps/kích thước từng bước cho tới khi gif <= MAXMB (mặc định 5MB).
# Dùng:
#   ./mp42gif.sh                 chuyển file mới
#   FORCE=1 ./mp42gif.sh         làm lại tất cả
#   FORCE=tên ./mp42gif.sh       làm lại file có tên chứa "tên"
#   ONLY=tên ./mp42gif.sh        chỉ làm (lại) đúng file tên đó, không đụng file khác
#   JOBS=1 ./mp42gif.sh          chuyển từng cái một (mặc định ba cái cùng lúc)
#   MAXMB=3 ./mp42gif.sh         đổi mức dung lượng tối đa
set -euo pipefail
cd "${GIFCAT_DIR:-$(dirname "$0")}"
MAXMB="${MAXMB:-5}"
LIMIT=$((MAXMB * 1024 * 1024))
command -v ffmpeg >/dev/null || { [ "${GIFCAT_LANG:-vi}" = en ] && echo "ffmpeg is missing: brew install ffmpeg" || echo "Thiếu ffmpeg: brew install ffmpeg"; exit 1; }
mkdir -p mp4 gif
# Các mức thử lần lượt: "fps:chiều_rộng_tối_đa"
LADDER=("15:480" "12:480" "10:360" "8:320")
shopt -s nullglob nocaseglob
convert() {
  local f="$1" name="$2" out="$3" ok=1 step fps w size
  for step in "${LADDER[@]}"; do
    fps="${step%%:*}"; w="${step##*:}"
    ffmpeg -nostdin -y -v error -i "$f" \
      -vf "fps=$fps,scale='min($w,iw)':-2:flags=lanczos,split[a][b];[a]palettegen=max_colors=128:stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
      -loop 0 "$out.tmp.gif" || { ok=""; break; }
    size=$(stat -f%z "$out.tmp.gif" 2>/dev/null || stat -c%s "$out.tmp.gif")
    [ "$size" -le "$LIMIT" ] && break
  done
  # Một video hỏng không được chặn các video còn lại
  if [ -z "$ok" ]; then
    rm -f "$out.tmp.gif"
    if [ "${GIFCAT_LANG:-vi}" = en ]; then echo "error $name: cannot convert this video"; else echo "lỗi   $name: không chuyển được video này"; fi
    return 0
  fi
  mv -f "$out.tmp.gif" "$out"
  echo "ok    $out ($(du -h "$out" | cut -f1), ${fps}fps, <=${w}px)"
}
for f in mp4/*.mp4; do
  name="$(basename "${f%.*}")"; out="gif/$name.gif"
  if [ -n "${ONLY:-}" ]; then
    [ "$name" = "$ONLY" ] || continue
  elif [ -f "$out" ]; then
    if [ -z "${FORCE:-}" ] || { [ "$FORCE" != "1" ] && [[ "$name" != *"$FORCE"* ]]; }; then
      echo "skip  $out"; continue
    fi
  fi
  convert "$f" "$name" "$out" &
  # bash có sẵn trên macOS chưa có "wait -n", nên tự đếm việc đang chạy
  while [ "$(jobs -rp | wc -l)" -ge "${JOBS:-3}" ]; do sleep 0.1; done
done
wait
