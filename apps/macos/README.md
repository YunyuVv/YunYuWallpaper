# 云屿壁纸 · macOS 客户端

简体中文系统显示「云屿壁纸」，英文系统显示「YunYu Wallpaper」。应用文件为 `YunYuWallpaper.app`，安装包按应用版本生成 `YunYuWallpaper-<版本号>.dmg`。升级时请先退出 `wallpaper.app`，新旧文件名不同，拖入应用程序目录不会自动覆盖旧文件。

在 Xcode 中打开 [wallpaper.xcodeproj](wallpaper.xcodeproj)，选择 `wallpaper` scheme 和 My Mac。SwiftUI 入口在 [wallpaperApp.swift](wallpaper/wallpaperApp.swift)。

从仓库根目录构建本地 Debug 版本，无需安装 Node.js 依赖。

```sh
xcodebuild -project apps/macos/wallpaper.xcodeproj -scheme wallpaper \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build
```

测试脚本位于 [scripts](scripts/)，独立检查的编译入口位于 [Tests](Tests/)。在本目录运行[检查清单](AGENTS.md)中的命令。更新源保留[原文件路径](../../version/version.json)。
