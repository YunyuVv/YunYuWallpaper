#!/bin/bash
# 独立检查用临时视频和离屏图层，不启动应用、不读取正式偏好或切换系统壁纸。
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-video-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT

# 复用缩略图检查生成的本地 H.264 素材。
bash scripts/check-media-thumbnails.sh --preview "$CHECK_DIRECTORY"
xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$(uname -m)-apple-macos26.2" -module-cache-path /tmp/wallpaper-thumbnail-module-cache \
    wallpaper/Models/MediaModels.swift wallpaper/Services/{MediaAccessService,ThumbnailCache,ScreenHelper,CurrentWallpaperStore}.swift \
    wallpaper/Services/{VideoPlaybackPolicy,VideoWallpaperSession,VideoWallpaperService}.swift \
    wallpaper/Models/MediaThumbnailRequest.swift wallpaper/Services/MediaThumbnailService.swift \
    wallpaper/Views/{MediaThumbnailView,VideoPlayerView}.swift \
    Tests/VideoWallpaperChecks.swift -o "$CHECK_DIRECTORY/VideoWallpaperChecks"
"$CHECK_DIRECTORY/VideoWallpaperChecks" "$CHECK_DIRECTORY/fixture.mov" "$@"
