# 云屿壁纸 · macOS 客户端

简体中文系统显示「云屿壁纸」，英文系统显示「YunYu Wallpaper」。应用文件为 `YunYuWallpaper.app`，安装包按应用版本生成 `YunYuWallpaper-<版本号>.dmg`。升级时请先退出 `wallpaper.app`，新旧文件名不同，拖入应用程序目录不会自动覆盖旧文件。

Debug 和 Release 都使用 `com.biliww.yunyuwallpaper`。两个构建共享 `~/Library/Application Support/YunYuWallpaper/`，首次启动从空库开始。旧测试版的偏好和素材不自动迁入。详见[安装和数据目录](../../docs/部署运维/macOS安装与更新.md)。

在 Xcode 中打开 [wallpaper.xcodeproj](wallpaper.xcodeproj)，选择 `wallpaper` scheme 和 My Mac。SwiftUI 入口在 [wallpaperApp.swift](wallpaper/wallpaperApp.swift)。

从仓库根目录构建本地 Debug 版本，无需安装 Node.js 依赖。

```sh
xcodebuild -project apps/macos/wallpaper.xcodeproj -scheme wallpaper \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build
```

测试脚本位于 [scripts](scripts/)，独立检查的编译入口位于 [Tests](Tests/)。在本目录运行[检查清单](AGENTS.md)中的命令。更新源保留[原文件路径](../../version/version.json)。

## 本机图库联调

按[服务端说明](../server/README.md)启动本机后台，默认地址为 [http://localhost:16666/admin](http://localhost:16666/admin)。使用 Debug 构建打开「在线探索 → 云屿图库」。只有目标设备含桌面、分类可见且已发布的作品会出现在列表中。无需将管理员密码或发布令牌交给客户端。

从 `apps/macos/` 执行以下检查，先按上文完成 Debug 构建。脚本使用内存 SwiftData、临时文件和离屏快照。默认不设置环境变量时只做离线检查，含[临时旧库升级、收藏重开与缓存淘汰](Tests/YunYuFavoriteChecks.swift)。联网模式另查首页刷新、缓存图片缩采样、下架作品保留和收藏页宽窄窗口。所有测试数据库、图库磁盘缓存均位于临时目录。

```sh
YUNYU_CHECK_URL=http://localhost:16666 bash scripts/check-wallpaper-gallery.sh
```

[连续预览与滚动检查](Tests/YunYuPreviewChecks.swift)可独立使用本地图片，不需要后台。准备一个图片目录，至少提供 12 张大小不超过 5 MB 的 PNG 文件，脚本最多读取 36 张，在临时缓存模拟精选、滚动到末行和离线回显。样图路径可替换，测试不导入或发布这些图。

```sh
YUNYU_CHECK_IMAGES="../../壁纸素材" bash scripts/check-wallpaper-gallery.sh
```

联网检查额外验证首页、分类与作品游标、搜索和排序，并生成 `yunyu-stage`、`yunyu`、`yunyu-narrow`、`yunyu-grid`、`yunyu-search` 和 `yunyu-topics` 等快照。目标库有可见专题时，还会核查专题详情和返回目录。验证精选切换布局时，在隔离环境按[专题说明](../../docs/产品设计/管理后台/README.md)将两件以上已发布的桌面壁纸加入可见的首页精选专题。

检查有测试数据的本机服务时，可在同一命令前追加 `YUNYU_CHECK_IMPORT=1`。从首页中按实际可用类型各选一件图片和视频进行下载、重复导入和损坏检查，临时文件在结束时清理。此模式需要至少一件已发布的桌面作品，检查两类资源时应准备两种类型。静态图检查包括进度、改名去重、已加入识别、取消与重试。脚本用替代回调检查一键设置，不修改系统壁纸。分辨率策略另用模拟屏幕尺寸做离线检查。

在 Xcode 的 Debug Scheme 环境变量中可用 `YUNYU_CATALOG_URL` 覆盖应用的图库根地址。检查脚本单独读取 `YUNYU_CHECK_URL`，只允许本机地址。Release 仅在应用的 Info.plist 配置 HTTPS 根地址 `YunYuCatalogURL` 时展示入口，当前没有配置线上域名。
