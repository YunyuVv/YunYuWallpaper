#!/bin/bash
# 复用 Debug 构建对象和真实 Info.plist，排除应用入口，避免触发启动检查。
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="${DERIVED_DATA_PATH:-/tmp/wallpaper-build-check}/Build"
ARCH="$(uname -m)"
OBJECTS="$ROOT/Intermediates.noindex/YunYuWallpaper.build/Debug/YunYuWallpaperMac.build/Objects-normal/$ARCH"
CHECK_DIRECTORY="$(mktemp -d /private/tmp/wallpaper-update-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
grep -v '/wallpaperApp.o$' "$OBJECTS/YunYuWallpaper.LinkFileList" > "$CHECK_DIRECTORY/objects"
xcrun swiftc -parse-as-library -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$ARCH-apple-macos26.2" -module-cache-path /tmp/wallpaper-gallery-module-cache \
    -I "$ROOT/Products/Debug" -Xlinker -filelist -Xlinker "$CHECK_DIRECTORY/objects" \
    Tests/macOS/UpdateServiceChecks.swift -o "$CHECK_DIRECTORY/UpdateServiceChecks"
"$CHECK_DIRECTORY/UpdateServiceChecks" "$ROOT/Products/Debug/YunYuWallpaper.app"
