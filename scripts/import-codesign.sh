#!/bin/bash
# Chỉ dùng trên GitHub Actions: nạp chứng chỉ ký từ CODESIGN_P12, CODESIGN_PASSWORD vào keychain tạm của máy build.
set -euo pipefail
[[ -n "${CI:-}" && -n "${RUNNER_TEMP:-}" ]] || { echo "Script này chỉ chạy trên GitHub Actions." >&2; exit 1; }
[[ -n "${CODESIGN_P12:-}" && -n "${CODESIGN_PASSWORD:-}" ]] || { echo "Thiếu secret CODESIGN_P12 hoặc CODESIGN_PASSWORD." >&2; exit 1; }

umask 077
keychain="$RUNNER_TEMP/codesign.keychain-db"
p12="$RUNNER_TEMP/codesign.p12"
password="$(openssl rand -hex 16)"
trap 'rm -f "$p12"' EXIT

base64 --decode <<< "$CODESIGN_P12" > "$p12"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 1800 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$p12" -k "$keychain" -P "$CODESIGN_PASSWORD" -T /usr/bin/codesign > /dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
security list-keychains -d user -s "$keychain" $(security list-keychains -d user | tr -d '"')
