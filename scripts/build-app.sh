#!/bin/bash
# Đóng gói "build/HA Music.app". Thêm --install để chép vào /Applications.
# Keychain gắn quyền đọc token với chữ ký, nên ký bằng chứng chỉ cố định nếu máy có (đổi bằng CODESIGN_IDENTITY).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh

name="HA Music"
app="build/$name.app"
version=0.11.0
identity="${CODESIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/"/{print $2; exit}')}"

swift build -c release --product HAMusic
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp "$(swift build -c release --show-bin-path)/HAMusic" "$app/Contents/MacOS/$name"
strip -Sx "$app/Contents/MacOS/$name"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>studio.naai.nhip</string>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleExecutable</key><string>$name</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSLocalNetworkUsageDescription</key><string>Để tìm và kết nối Home Assistant, Music Assistant trong mạng nhà.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>Để xoá file nhạc trên ổ mạng khi bạn chọn xoá cả file.</string>
  <key>NSBonjourServices</key><array><string>_mass._tcp</string><string>_home-assistant._tcp</string></array>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
PLIST
codesign --force --sign "${identity:--}" "$app"
if [[ "${1:-}" == --install ]]; then
  rm -rf "/Applications/$name.app"
  cp -R "$app" /Applications/
fi
du -sh "$app"
