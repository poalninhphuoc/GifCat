#!/usr/bin/env bash
# Đóng gói app: ./app/build.sh  ->  GifCat.app ở thư mục gốc
set -euo pipefail
cd "$(dirname "$0")/.."
# APP=... BUNDLE_ID=... để đóng gói bản thử riêng, không đụng cài đặt của bản đang dùng
APP="${APP:-GifCat.app}"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp mp42gif.sh sticker.sh "$APP/Contents/Resources/"
# Ảnh không kèm trong repo: có thì dùng, không thì app dùng icon mặc định
if [ -f app/logo.jpg ]; then cp app/logo.jpg "$APP/Contents/Resources/"; fi
cp -R app/en.lproj app/vi.lproj app/samples "$APP/Contents/Resources/"
ICON=app/icon.png
[ -f "$ICON" ] || ICON=app/icon-default.png
ICONS="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONS"
for n in 16 32 128 256 512; do
  sips -z $n $n "$ICON" --out "$ICONS/icon_${n}x${n}.png" >/dev/null
  sips -z $((n*2)) $((n*2)) "$ICON" --out "$ICONS/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$ICONS" -o "$APP/Contents/Resources/AppIcon.icns"
# ARCHS="arm64 x86_64" ./app/build.sh  -> bản chạy được cả máy Intel
BIN="$(mktemp -d)"
for arch in ${ARCHS:-$(uname -m)}; do
  swiftc -O -parse-as-library -target "$arch-apple-macos26.0" app/*.swift -o "$BIN/$arch"
done
lipo -create "$BIN"/* -output "$APP/Contents/MacOS/GifCat"
VERSION="${VERSION:-1.0}"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>GifCat</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID:-local.gitcat}</string>
  <key>CFBundleExecutable</key><string>GifCat</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>vi</string></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
# Ký bằng chứng chỉ cố định (nếu máy có) để Keychain không hỏi lại sau mỗi lần đóng gói
ID="$(security find-identity -v -p codesigning | awk '/"Apple Development/ {print $2; exit}')"
codesign --force --sign "${ID:--}" "$APP"
echo "Đã đóng gói $APP"
