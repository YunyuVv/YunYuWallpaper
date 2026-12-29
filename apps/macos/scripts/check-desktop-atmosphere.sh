#!/bin/bash
# 独立编译真实合成器，用内存后端验证桌面氛围，不修改用户系统壁纸。
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-desktop-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -module-cache-path /tmp/wallpaper-desktop-module-cache -framework AppKit \
    "$PROJECT_ROOT/wallpaper/Models/WindowScarfLayout.swift" \
    "$PROJECT_ROOT/wallpaper/Models/WindowDecorationSeason.swift" \
    "$PROJECT_ROOT/wallpaper/Models/DesktopAtmosphereModels.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopSeasonArtwork.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopWallpaperRenderer.swift" \
    "$PROJECT_ROOT/wallpaper/Services/AppDataPaths.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopAtmosphereService.swift" \
    "$PROJECT_ROOT/wallpaper/Services/ScreenHelper.swift" \
    "$PROJECT_ROOT/Tests/DesktopAtmosphereChecks.swift" \
    -o "$CHECK_DIRECTORY/DesktopAtmosphereChecks"
"$CHECK_DIRECTORY/DesktopAtmosphereChecks" "$@"
