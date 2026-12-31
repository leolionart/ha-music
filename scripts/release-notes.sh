#!/bin/bash
# In phần CHANGELOG của một phiên bản, kèm hướng dẫn cài lần đầu. Báo lỗi nếu phiên bản chưa có trong CHANGELOG.
set -euo pipefail
cd "$(dirname "$0")/.."

notes="$(awk -v title="## $1" '$0 == title {on = 1; next} /^## / {on = 0} on' CHANGELOG.md | sed '/./,$!d')"
[[ -n "$notes" ]] || { echo "CHANGELOG.md chưa có mục ## $1" >&2; exit 1; }
cat <<TEXT
$notes

## Cài đặt

Cần macOS 26 trở lên, máy Apple Silicon. Tải file DMG, kéo HA Music vào Applications.

App chưa được Apple công chứng nên macOS chặn lần mở đầu: vào **System Settings → Privacy & Security**, chọn **Open Anyway**. Các bản sau cập nhật ngay trong app.
TEXT
