#!/bin/bash
# 独立编译真实合成器，用内存后端验证桌面氛围，不修改用户系统壁纸。
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-desktop-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$(uname -m)-apple-macos26.2" -module-cache-path /tmp/wallpaper-desktop-module-cache -framework AppKit \
    "$PROJECT_ROOT/macOS/Models/WindowScarfLayout.swift" \
    "$PROJECT_ROOT/macOS/Models/WindowDecorationSeason.swift" \
    "$PROJECT_ROOT/macOS/Models/DesktopAtmosphereModels.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopSeasonArtwork.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopWallpaperRenderer.swift" \
    "$PROJECT_ROOT/macOS/App/AppDataPaths.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopAtmosphereService.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/ScreenHelper.swift" \
    "$PROJECT_ROOT/macOS/Models/MediaModels.swift" \
    "$PROJECT_ROOT/macOS/Services/"{ThumbnailCache,MediaAccessService,MediaRemoval}.swift \
    "$PROJECT_ROOT/macOS/WallpaperEngine/"{CurrentWallpaperStore,WallpaperService,WallpaperChanges}.swift \
    "$PROJECT_ROOT/macOS/WallpaperEngine/"{VideoPlaybackPolicy,VideoWallpaperSession,VideoWallpaperService}.swift \
    "$PROJECT_ROOT/Tests/macOS/WallpaperChangeChecks.swift" \
    "$PROJECT_ROOT/Tests/macOS/DesktopAtmosphereChecks.swift" \
    -o "$CHECK_DIRECTORY/DesktopAtmosphereChecks"
"$CHECK_DIRECTORY/DesktopAtmosphereChecks" "$@"
