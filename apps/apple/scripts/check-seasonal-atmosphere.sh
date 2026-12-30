#!/bin/bash
# 独立编译并检查四季静态窗口装饰，不修改用户壁纸或系统辅助功能权限。
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-scarf-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT

xcrun swiftc \
    -swift-version 6 \
    -default-isolation MainActor \
    -warnings-as-errors \
    -module-cache-path /tmp/wallpaper-scarf-module-cache \
    -framework AppKit -framework ApplicationServices \
    "$PROJECT_ROOT/macOS/Models/WindowScarfLayout.swift" \
    "$PROJECT_ROOT/macOS/Models/WindowDecorationSeason.swift" \
    "$PROJECT_ROOT/macOS/Models/DesktopAtmosphereModels.swift" \
    "$PROJECT_ROOT/macOS/App/AppDataPaths.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopAtmosphereService.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopWallpaperRenderer.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/DesktopSeasonArtwork.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/ScreenHelper.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/FocusedWindowTracker.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/WindowDragFollower.swift" \
    "$PROJECT_ROOT/macOS/WallpaperEngine/SeasonalAtmosphereService.swift" \
    "$PROJECT_ROOT/macOS/Views/WindowScarfView.swift" \
    "$PROJECT_ROOT/macOS/Views/WindowDecorationArtwork.swift" \
    "$PROJECT_ROOT/Tests/macOS/SeasonalAtmosphereChecks.swift" \
    -o "$CHECK_DIRECTORY/SeasonalAtmosphereChecks"

if [[ " $* " == *" --live "* ]]; then
    xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
        -module-cache-path /tmp/wallpaper-scarf-module-cache -framework AppKit \
        -parse-as-library "$PROJECT_ROOT/Tests/macOS/WindowScarfFixture.swift" \
        -o "$CHECK_DIRECTORY/WindowScarfFixture"
    "$CHECK_DIRECTORY/SeasonalAtmosphereChecks" --fixture "$CHECK_DIRECTORY/WindowScarfFixture" "$@"
else
    "$CHECK_DIRECTORY/SeasonalAtmosphereChecks" "$@"
fi
