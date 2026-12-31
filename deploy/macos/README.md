# macOS 安装与更新

## 安装和登录项

应用文件是 `YunYuWallpaper.app`，简体中文显示「云屿壁纸」。安装包按 `YunYuWallpaper-<版本号>.dmg` 命名。升级时先退出旧版，将新应用拖到「应用程序」。早期文件名为 `wallpaper.app`，两者可能同时存在，启动时确认打开的是新版本。

在「设置 → 通用」中开启「登录时打开」后，[AutoLaunchService](../../apps/apple/macOS/App/AutoLaunchService.swift)向系统注册主应用。如果系统要求批准，在 macOS 系统设置的登录项中允许该应用。等待批准期间，客户端会显示未启用。

## 更新来源

- [AppBrand](../../apps/apple/macOS/App/AppBrand.swift)提供默认的 [JSON 版本清单](../../version/version.json)。同一 Bundle ID 内已保存的更新地址保持不变，可从「设置 → 高级 → 更新地址」查看。
- [UpdateService](../../apps/apple/macOS/Services/UpdateService.swift)检查版本并下载更新包，下载后可在 Finder 中查看。安装由用户完成。早期 Sparkle 与静默替换方案见[历史归档](../../docs/历史归档/README.md)。
- 重构版从 `1.0.0 (10300)` 起算。清单指向 GitHub 旧仓库的 `wallpaper-<版本号>.dmg` 时，新客户端忽略该安装包和对应的最低版本。
- [Mac 版本配置](../../apps/apple/macOS/App/Version.xcconfig)中的 `MARKETING_VERSION` 对应清单的 `version`，`CURRENT_PROJECT_VERSION` 对应正整数 `build`。Debug 和 Release 保持一致。同版本补发时提高构建号。发布前在 `apps/apple/` 按[构建指南](../../apps/apple/AGENTS.md)构建并运行 `bash scripts/check-updates.sh`，核对应用包和仓库清单输出。
- 推送 `main` 时，[主工作流](../../.github/workflows/build-dmg.yml)仅在 `apps/apple/macOS/App/Version.xcconfig` 改动时检查版本，首次迁移从推送前的旧工程读取基准。移动端版本独立维护。Debug 和 Release 的三段式 `MARKETING_VERSION` 必须一致，且高于整次推送前的版本和已有的全部 `vX.Y.Z` 标签。仅修改 Swift 文件或提高构建号不会自动打包。失败且尚未打标签时，可以从 Actions 手动选择 main 补发，仍会检查已有标签。
- 默认使用 `macos-latest`。若 GitHub 因 ARM 构建机不足取消任务，先确认未生成目标标签、`main` 仍对应预期代码，再从仓库根目录运行 `gh workflow run build-dmg.yml --ref main -f use_intel=true`。该次改用 `macos-26-intel`，两种构建机都会在打包前用 `lipo` 校验主程序包含 arm64 和 x86_64。
- macOS 从[统一工程](../../apps/apple/YunYuWallpaper.xcodeproj)选择 `YunYuWallpaperMac`，使用 Release 优化和分文件编译，核对应用包版本后创建对应提交的 GitHub Release。[备用工作流](../../.github/workflows/build-dmg-back.yml)仍使用独立的 `main-back` 分支。更新清单前核对实际 Release 的版本、文件名、下载地址和文件元数据。旧版下载链接指向原仓库已发布的文件，不能只按新品牌批量替换。
- [本地构建](../../apps/apple/macOS/README.md)使用无签名配置。构建成功和 DMG 完整性检查不能替代分发签名、公证及安装验证。

## 同步客户端下载页

GitHub Release 发布后，核对标签指向、DMG 校验结果和包内的版本与构建号，再更新 [version.json](../../version/version.json)。用实际文件填写下载地址、发布日期、字节数和 SHA-256，按支持范围确定最低版本。[官网按钮](../../apps/server/src/app/%28web%29/download/page.tsx)在网站构建时读取同一份清单。仅改清单不会触发[服务端自动发布](../README.md#main-自动发布)，需随网站发布后核对线上 `/download` 的链接和大小。

## 测试版标识与数据目录

当前 Bundle ID 为 `com.biliww.yunyuwallpaper`。启动前退出仍在运行的旧版本。即使文件同名，使用旧标识 `com.biliww.wallpaper` 的测试版与当前版本也分别保存偏好与数据。新版首次启动时使用空素材库，按需重新导入素材、添加收藏和配置规则。使用开机自启或窗口跟随时，检查新应用的登录项与辅助功能权限。

在「设置 → 高级 → 监控与诊断」核对[应用数据路径](../../docs/技术架构/macOS/README.md#应用标识与数据目录)。数据库应为 `~/Library/Application Support/YunYuWallpaper/default.store`。首次启动不会读取旧沙盒或用户级 `Application Support/default.store`。不要按通用文件名删除数据库。清理旧版前先确认实际归属，保护外部文件，检查各屏幕和桌面空间是否仍引用旧素材或季节合成图。
