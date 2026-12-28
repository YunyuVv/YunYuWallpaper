#!/bin/bash
# 直接编译 Bing 模型和网络服务，默认不联网、不启动主应用。
set -euo pipefail
cd "$(dirname "$0")/.."
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-bing-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
xcrun swiftc -parse-as-library -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -target "$(uname -m)-apple-macos26.2" -module-cache-path /tmp/wallpaper-bing-module-cache \
    wallpaper/Models/BingModels.swift wallpaper/Services/BingWallpaperService.swift \
    Tests/BingWallpaperChecks.swift -o "$CHECK_DIRECTORY/BingWallpaperChecks"
"$CHECK_DIRECTORY/BingWallpaperChecks" "$@"
