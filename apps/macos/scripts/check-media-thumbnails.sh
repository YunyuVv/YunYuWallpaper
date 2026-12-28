#!/bin/bash
# 独立生成测试媒体并检查缩略图，不读取正式素材库或更换壁纸。
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-thumbnail-check.XXXXXX)"
CHECK_ARCH="$(uname -m)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$CHECK_ARCH-apple-macos26.2" \
    -module-cache-path /tmp/wallpaper-thumbnail-module-cache -framework AppKit -framework AVFoundation \
    "$PROJECT_ROOT/wallpaper/Models/MediaThumbnailRequest.swift" \
    "$PROJECT_ROOT/wallpaper/Services/MediaThumbnailService.swift" \
    "$PROJECT_ROOT/wallpaper/Services/ThumbnailCache.swift" \
    "$PROJECT_ROOT/Tests/MediaThumbnailChecks.swift" \
    -o "$CHECK_DIRECTORY/MediaThumbnailChecks"
"$CHECK_DIRECTORY/MediaThumbnailChecks" "$@"
