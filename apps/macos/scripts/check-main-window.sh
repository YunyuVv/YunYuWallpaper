#!/bin/bash
# 在独立 SwiftUI 应用中检查主窗口生命周期，不启动正式 wallpaper、不加载用户素材库。
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK_DIRECTORY="$(mktemp -d /tmp/wallpaper-main-window-check.XXXXXX)"
trap 'rm -rf "$CHECK_DIRECTORY"' EXIT
CHECK_APP="$CHECK_DIRECTORY/MainWindowLaunchChecks.app"
mkdir -p "$CHECK_APP/Contents/MacOS"
cat > "$CHECK_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MainWindowLaunchChecks</string>
<key>CFBundleIdentifier</key><string>com.biliww.yunyuwallpaper.window-checks</string>
<key>CFBundleName</key><string>MainWindowLaunchChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.2</string>
</dict></plist>
PLIST

xcrun swiftc -swift-version 6 -default-isolation MainActor -warnings-as-errors \
    -module-cache-path /tmp/wallpaper-window-module-cache -framework AppKit -framework SwiftUI \
    "$PROJECT_ROOT/wallpaper/Services/WindowManager.swift" \
    "$PROJECT_ROOT/wallpaper/Services/MainWindowDelegateProxy.swift" \
    "$PROJECT_ROOT/wallpaper/Views/MainWindowSceneBridge.swift" \
    "$PROJECT_ROOT/wallpaper/Views/MainWindowCommands.swift" \
    "$PROJECT_ROOT/Tests/MainWindowLaunchChecks.swift" \
    -o "$CHECK_APP/Contents/MacOS/MainWindowLaunchChecks"

# 通过 Launch Services 发送正常的打开应用事件，等同 Finder/Dock 打开，不依赖直接执行二进制的偶然状态。
/usr/bin/open -n -W --stdout "$CHECK_DIRECTORY/output.log" --stderr "$CHECK_DIRECTORY/error.log" "$CHECK_APP" --args --result "$CHECK_DIRECTORY/result"
cat "$CHECK_DIRECTORY/output.log"
cat "$CHECK_DIRECTORY/error.log" >&2
test "$(cat "$CHECK_DIRECTORY/result")" = "0"

# 再以直接执行方式冷启动，覆盖类似调试器运行二进制时没有初始打开事件的情况。
"$CHECK_APP/Contents/MacOS/MainWindowLaunchChecks" --result "$CHECK_DIRECTORY/direct-result"
test "$(cat "$CHECK_DIRECTORY/direct-result")" = "0"
