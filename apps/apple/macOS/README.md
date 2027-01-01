# 云屿壁纸 · macOS 客户端

简体中文系统显示「云屿壁纸」，英文系统显示「YunYu Wallpaper」。应用文件为 `YunYuWallpaper.app`，安装包按应用版本生成 `YunYuWallpaper-<版本号>.dmg`。升级时请先退出 `wallpaper.app`，新旧文件名不同，拖入应用程序目录不会自动覆盖旧文件。

Debug 和 Release 都使用 `com.biliww.yunyuwallpaper`。两个构建共享 `~/Library/Application Support/YunYuWallpaper/`，首次启动从空库开始。旧测试版的偏好和素材不自动迁入。详见[安装和数据目录](../../../deploy/macos/README.md)。

在 Xcode 中打开 [YunYuWallpaper.xcodeproj](../YunYuWallpaper.xcodeproj)，选择 `YunYuWallpaperMac` scheme 和 My Mac。SwiftUI 入口在 [wallpaperApp.swift](App/wallpaperApp.swift)。

[版本号](App/Version.xcconfig)独立于移动端维护。从仓库根目录构建本地 Debug 版本，无需安装 Node.js 依赖。

```sh
xcodebuild -project apps/apple/YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMac \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build
```

测试脚本位于 [scripts](../scripts/)，独立检查的编译入口位于 [Tests](../Tests/macOS/)。在 `apps/apple/` 运行[检查清单](../AGENTS.md)中的命令。更新源保留[原文件路径](../../../version/version.json)。

## 发现页验证

Mac Target 从仓库中引用[内置图](../../server/public/hills.jpg)，无需运行服务端。先按上文构建，再执行 `bash scripts/check-wallpaper-gallery.sh`。默认使用独立目录模拟公开首页和离线场景，核对 `welcome`、`daily`、`daily-narrow`、`standard-toolbar` 与 `immersive-toolbar`。联网检查另生成 `discover-live`。启用临时导入时，以回调代替桌面设置，检查推荐版本和本地副本复用。

## 动态预览验证

在 `apps/apple/` 完成 Debug 构建后运行 `bash scripts/check-wallpaper-gallery.sh`。默认复用临时生成的 H.264 视频检查本地播放、悬停抢占、暂停、进度定位、循环、恢复、释放和地址限制。同时检查跨页滚动、收藏关联、模拟日期的换图选项和分屏回退。查看生成的 `menubar.png`、`rotation.png` 与 `library-restored.png` 核对控件布局。以下命令另外通过公开图库播放一件动态作品，生成 `video-preview`、`video-desktop`、`video-narrow` 快照。仅验证预览，不开启成品导入或更换桌面。

```sh
YUNYU_CHECK_URL=production YUNYU_CHECK_PREVIEW=1 bash scripts/check-wallpaper-gallery.sh
```

## 云屿图库地址

Debug 和 Release 默认使用[正式图库根地址](../Shared/Services/YunYuCatalogConfiguration.swift)。在「设置 → 高级 → 云屿图库 → 服务器地址」输入域名或 HTTPS 根地址，不带 `/admin`、`/api/v1` 或查询参数。保存后立即切换，恢复默认会切回正式图库。切换不会删除旧来源的在线收藏或本地壁纸。

通过正式公开接口验证首页、分类、收藏、详情、下载与导入时，在 `apps/apple/` 完成 Debug 构建后运行以下命令。脚本只写入临时目录和内存库，不修改系统壁纸。

```sh
YUNYU_CHECK_URL=production YUNYU_CHECK_IMPORT=1 bash scripts/check-wallpaper-gallery.sh
```

## 本机图库联调

按[服务端说明](../../server/README.md)启动本机后台，默认地址为 [http://localhost:16666/admin](http://localhost:16666/admin)。在 Debug 版「设置 → 高级 → 云屿图库」中保存 `http://localhost:16666` 后从顶部导航打开「云屿图库」。只有目标设备含桌面、分类可见且已发布的作品会出现在列表中。无需将管理员密码或发布令牌交给客户端。

从 `apps/apple/` 执行以下检查，先按上文完成 Debug 构建。脚本使用内存 SwiftData、临时文件和离屏快照。默认不设置环境变量时只做离线检查，含[临时旧库升级、收藏重开与缓存淘汰](../Tests/macOS/YunYuFavoriteChecks.swift)。联网模式另查首页刷新、缓存图片缩采样、下架作品保留和收藏页宽窄窗口。所有测试数据库、图库磁盘缓存均位于临时目录。

```sh
YUNYU_CHECK_URL=http://localhost:16666 bash scripts/check-wallpaper-gallery.sh
```

[连续预览与滚动检查](../Tests/macOS/YunYuPreviewChecks.swift)可独立使用本地图片，不需要后台。默认离线检查覆盖翻页失败后的续载和同一地址的封面重试。另可提供至少 12 张大小不超过 5 MB 的 PNG 文件，脚本最多读取 36 张，在临时缓存模拟精选、滚动到末行和离线回显，并用内存库生成明暗两种发现页和桌面预览。样图路径可替换，测试不写入正式素材库或发布这些图。

```sh
YUNYU_CHECK_IMAGES="../../壁纸素材" bash scripts/check-wallpaper-gallery.sh
```

联网检查额外验证首页、分类与作品游标、搜索和排序，并生成 `yunyu-stage`、`yunyu`、`yunyu-narrow`、`yunyu-grid`、`yunyu-search` 和 `yunyu-topics` 等快照。目标库有可见专题时，还会核查专题详情和返回目录。验证精选切换布局时，在隔离环境按[专题说明](../../../docs/产品设计/管理后台/README.md)将两件以上已发布的桌面壁纸加入可见的首页精选专题。

检查有测试数据的本机服务时，可在同一命令前追加 `YUNYU_CHECK_IMPORT=1`。从首页中按实际可用类型各选一件图片和视频进行下载、重复导入和损坏检查，临时文件在结束时清理。此模式需要至少一件已发布的桌面作品，检查两类资源时应准备两种类型。静态图检查包括进度、改名去重、已加入识别、取消与重试。脚本用替代回调检查一键设置，不修改系统壁纸。分辨率策略另用模拟屏幕尺寸做离线检查。

应用优先读取手动保存的有效根地址。未设置时依次考虑 Debug 的 `YUNYU_CATALOG_URL`、Info.plist 中的 HTTPS 地址 `YunYuCatalogURL`、内置正式地址。只有 Debug 允许 localhost 和 127.0.0.1 的 HTTP，Release 会忽略这类偏好。独立检查只允许本机或内置正式地址。
