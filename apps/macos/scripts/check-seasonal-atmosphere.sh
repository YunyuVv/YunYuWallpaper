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
    "$PROJECT_ROOT/wallpaper/Models/WindowScarfLayout.swift" \
    "$PROJECT_ROOT/wallpaper/Models/WindowDecorationSeason.swift" \
    "$PROJECT_ROOT/wallpaper/Models/DesktopAtmosphereModels.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopAtmosphereService.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopWallpaperRenderer.swift" \
    "$PROJECT_ROOT/wallpaper/Services/DesktopSeasonArtwork.swift" \
    "$PROJECT_ROOT/wallpaper/Services/ScreenHelper.swift" \
    "$PROJECT_ROOT/wallpaper/Services/FocusedWindowTracker.swift" \
    "$PROJECT_ROOT/wallpaper/Services/WindowDragFollower.swift" \
    "$PROJECT_ROOT/wallpaper/Services/LegacyAppData.swift" \
    "$PROJECT_ROOT/wallpaper/Services/SeasonalAtmosphereService.swift" \
    "$PROJECT_ROOT/wallpaper/Views/WindowScarfView.swift" \
    "$PROJECT_ROOT/wallpaper/Views/WindowDecorationArtwork.swift" \
    "$PROJECT_ROOT/Tests/SeasonalAtmosphereChecks.swift" \
    -o "$CHECK_DIRECTORY/SeasonalAtmosphereChecks"

if [[ " $* " == *" --live "* ]]; then
    xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
        -module-cache-path /tmp/wallpaper-scarf-module-cache -framework AppKit \
        -parse-as-library "$PROJECT_ROOT/Tests/WindowScarfFixture.swift" \
        -o "$CHECK_DIRECTORY/WindowScarfFixture"
    "$CHECK_DIRECTORY/SeasonalAtmosphereChecks" --fixture "$CHECK_DIRECTORY/WindowScarfFixture" "$@"
else
    "$CHECK_DIRECTORY/SeasonalAtmosphereChecks" "$@"
fi
