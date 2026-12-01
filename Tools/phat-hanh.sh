#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Phát hành bản Tiện Ích Mac cho máy khác, lên GitHub Releases của repo riêng.
#
#   Tools/phat-hanh.sh 1.0.1 "Ghi chú thay đổi"
#
# Các bước: ghi số phiên bản vào FORK_VERSION, build --fork (bundle vn.tienichmac.app,
# tự cập nhật từ trunghiepmkt/tien-ich-mac), đóng DMG, đẩy mã nguồn (GPL) rồi tạo release.
# Máy khác bấm "Kiểm tra cập nhật" sẽ tải DMG này và tự cài đè.
# Các bản phải ký cùng một chứng thư trên máy này (Tools/setup-signing.sh) thì máy khác
# mới nhận bản cập nhật; mất chứng thư = máy khác phải cài tay lại một lần.
set -euo pipefail
cd "$(dirname "$0")/.."

REPO="trunghiepmkt/tien-ich-mac"
REMOTE="tienichmac"
APP_NAME="Tiện Ích Mac"

VERSION="${1:-$(tr -d ' \n' < FORK_VERSION)}"
NOTES="${2:-Bản $VERSION}"
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { echo "✗ Phiên bản phải dạng 1.2.3" >&2; exit 2; }
if gh release view "v$VERSION" -R "$REPO" >/dev/null 2>&1; then
    echo "✗ Đã có release v$VERSION, hãy tăng số phiên bản" >&2; exit 2
fi
echo "$VERSION" > FORK_VERSION

./build.sh --fork
APP="build/stage/$APP_NAME.app"
codesign -dr - "$APP" 2>&1 | grep -q 'identifier "vn.tienichmac.app"' \
    || { echo "✗ Bản build không mang bundle vn.tienichmac.app" >&2; exit 1; }

DMG_APP_NAME="$APP_NAME" DMG_FILE_PREFIX="Tien-Ich-Mac" DMG_HINT="Kéo app vào thư mục Applications · lần đầu: chuột phải → Mở" ./Tools/make-dmg.sh
DMG="dist/Tien-Ich-Mac-$VERSION.dmg"

git remote get-url "$REMOTE" >/dev/null 2>&1 \
    || git remote add "$REMOTE" "https://github.com/$REPO.git"
BRANCH="$(git branch --show-current)"
git push "$REMOTE" "$BRANCH:main"

gh release create "v$VERSION" "$DMG" -R "$REPO" --target main \
    --title "Tiện Ích Mac $VERSION" --notes "$NOTES"
echo "✓ Đã phát hành v$VERSION: https://github.com/$REPO/releases/tag/v$VERSION"
