#!/bin/bash
# Đóng gói "build/HA Music.app" thành DMG (người dùng tải) và ZIP (app tự cập nhật), kèm mã SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."

app="build/HA Music.app"
version="$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)"
name="HA-Music-$version"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT

rm -rf build/dist
mkdir -p build/dist
ditto -c -k --keepParent "$app" "build/dist/$name.zip"
cp -R "$app" "$root/"
ln -s /Applications "$root/Applications"
hdiutil create -quiet -volname "HA Music" -srcfolder "$root" -ov -format UDZO "build/dist/$name.dmg"
(cd build/dist && shasum -a 256 "$name.dmg" "$name.zip" | tee checksums.txt)
