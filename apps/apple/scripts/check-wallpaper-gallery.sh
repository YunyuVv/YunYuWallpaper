#!/bin/bash
# 链接已构建的 Debug 对象，排除应用入口，避免初始化正式偏好、规则和用户数据库。
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="${DERIVED_DATA_PATH:-/tmp/wallpaper-build-check}/Build"
ARCH="$(uname -m)"
OBJECTS="$ROOT/Intermediates.noindex/YunYuWallpaper.build/Debug/YunYuWallpaperMac.build/Objects-normal/$ARCH"
CHECK_DIRECTORY="$(mktemp -d /private/tmp/wallpaper-gallery-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
# 命令行检查程序不在应用包内，复制实际构建出的内置壁纸供 Bundle.main 读取。
cp "$ROOT/Products/Debug/YunYuWallpaper.app/Contents/Resources/hills.jpg" "$CHECK_DIRECTORY/hills.jpg"
# 复用缩略图专项检查生成的两秒无声测试片，不依赖用户素材或外部编码器。
bash scripts/check-media-thumbnails.sh --preview "$CHECK_DIRECTORY"
grep -v '/wallpaperApp.o$' "$OBJECTS/YunYuWallpaper.LinkFileList" > "$CHECK_DIRECTORY/objects"
xcrun swiftc -parse-as-library -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$ARCH-apple-macos26.2" -module-cache-path /tmp/wallpaper-gallery-module-cache \
    -I "$ROOT/Products/Debug" -Xlinker -filelist -Xlinker "$CHECK_DIRECTORY/objects" \
    Tests/macOS/WallpaperGalleryChecks.swift Tests/macOS/YunYuCatalogChecks.swift Tests/macOS/YunYuFavoriteChecks.swift Tests/macOS/YunYuPreviewChecks.swift Tests/macOS/StorageChecks.swift -o "$CHECK_DIRECTORY/WallpaperGalleryChecks"
"$CHECK_DIRECTORY/WallpaperGalleryChecks" "$CHECK_DIRECTORY" "${1:-/tmp/wallpaper-gallery-previews}"
