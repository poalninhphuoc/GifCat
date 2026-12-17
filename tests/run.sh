#!/usr/bin/env bash
# Kiểm tra: ./tests/run.sh  (cần ffmpeg)
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

swiftc -parse-as-library -typecheck app/*.swift
swiftc app/XDownload.swift app/Store.swift app/Telegram.swift app/Similar.swift tests/main.swift -o "$tmp/unit"
# Bản đổi cỡ và giảm khung của một GIF mẫu, để thử dò nghi trùng
ffmpeg -v error -y -i app/samples/mau-1.gif -vf "fps=8,scale=160:-1" "$tmp/nho.gif"
SMALL_GIF="$tmp/nho.gif" "$tmp/unit"

# Một file hỏng không được chặn file tốt
mkdir -p "$tmp/mp4" "$tmp/gif"
echo hong > "$tmp/mp4/a-hong.mp4"
ffmpeg -v error -y -f lavfi -i testsrc=d=1:s=160x120 -pix_fmt yuv420p "$tmp/mp4/b-tot.mp4"
GIFCAT_DIR="$tmp" ./mp42gif.sh >/dev/null 2>&1
[ -f "$tmp/gif/b-tot.gif" ] && [ ! -f "$tmp/gif/a-hong.gif" ] && echo "ok    chuyển GIF bỏ qua file hỏng"
rm "$tmp/mp4/a-hong.mp4"
echo hong > "$tmp/gif/a-hong.gif"
GIFCAT_DIR="$tmp" ./sticker.sh gif/a-hong.gif gif/b-tot.gif >/dev/null 2>&1
[ -f "$tmp/sticker/b-tot.webm" ] && [ ! -f "$tmp/sticker/a-hong.webm" ] && echo "ok    tạo sticker bỏ qua file hỏng"
