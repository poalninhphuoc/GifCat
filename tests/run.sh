#!/usr/bin/env bash
# Kiểm tra: ./tests/run.sh  (cần ffmpeg). Ba phần độc lập chạy cùng lúc, phần nào hỏng cũng báo.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

types() { swiftc -parse-as-library -typecheck app/*.swift; }

unit() {
  # Bản đổi cỡ và giảm khung của một GIF mẫu, để thử dò nghi trùng
  ffmpeg -nostdin -v error -y -i app/samples/mau-1.gif -vf "fps=8,scale=160:-1" "$tmp/nho.gif"
  swiftc app/XDownload.swift app/Store.swift app/Telegram.swift app/Similar.swift app/Vault.swift app/Jobs.swift app/Backup.swift \
    tests/main.swift -o "$tmp/unit"
  SMALL_GIF="$tmp/nho.gif" "$tmp/unit"
}

expect() { if [ "$1" = 0 ]; then echo "ok    $2"; else echo "FAIL  $2"; bad=1; fi; }

scripts() {
  local d="$tmp/data" bad=0 r
  # Một file hỏng không được chặn file tốt
  mkdir -p "$d/mp4" "$d/gif"
  echo hong > "$d/mp4/a-hong.mp4"
  ffmpeg -nostdin -v error -y -f lavfi -i testsrc=d=1:s=160x120 -pix_fmt yuv420p "$d/mp4/b-tot.mp4"
  GIFCAT_DIR="$d" ./mp42gif.sh >/dev/null 2>&1 || true
  r=1; [ -f "$d/gif/b-tot.gif" ] && [ ! -f "$d/gif/a-hong.gif" ] && r=0
  expect $r "chuyển GIF bỏ qua file hỏng"
  rm "$d/mp4/a-hong.mp4"

  # Làm lại đúng một file: tên khác chứa tên này thì không đụng tới
  cp "$d/mp4/b-tot.mp4" "$d/mp4/b-tot_1.mp4"
  cp "$d/gif/b-tot.gif" "$d/gif/b-tot_1.gif"
  touch -t 202001010000 "$d/gif/b-tot.gif" "$d/gif/b-tot_1.gif"
  ONLY=b-tot GIFCAT_DIR="$d" ./mp42gif.sh >/dev/null 2>&1 || true
  r=1; [ "$d/gif/b-tot.gif" -nt "$d/gif/b-tot_1.gif" ] && r=0
  expect $r "làm lại một GIF không đụng file tên gần giống"

  echo hong > "$d/gif/a-hong.gif"
  GIFCAT_DIR="$d" ./sticker.sh gif/a-hong.gif gif/b-tot.gif >/dev/null 2>&1 || true
  r=1; [ -f "$d/sticker/b-tot.webm" ] && [ ! -f "$d/sticker/a-hong.webm" ] && r=0
  expect $r "tạo sticker bỏ qua file hỏng"
  return $bad
}

pids=()
for part in types unit scripts; do
  (set -e; $part) > "$tmp/$part.log" 2>&1 &
  pids+=($!)
done
code=0; i=0
for part in types unit scripts; do
  if ! wait "${pids[$i]}"; then code=1; echo "FAIL  phần $part"; fi
  cat "$tmp/$part.log"
  i=$((i + 1))
done
exit $code
