# macOS 安装与更新

## 安装和登录项

应用文件是 `YunYuWallpaper.app`，简体中文显示「云屿壁纸」。安装包按 `YunYuWallpaper-<版本号>.dmg` 命名。升级时先退出旧版，将新应用拖到「应用程序」。早期文件名为 `wallpaper.app`，两者可能同时存在，启动时确认打开的是新版本。

在「设置 → 系统」中开启「开机自启」后，[AutoLaunchService](../../apps/macos/wallpaper/Services/AutoLaunchService.swift)向系统注册主应用。如果系统要求批准，在 macOS 系统设置的登录项中允许该应用。等待批准期间，客户端会显示未启用。

## 更新来源

- [AppBrand](../../apps/macos/wallpaper/Models/AppBrand.swift)提供默认的 [JSON 版本清单](../../version/version.json)。用户已保存的更新地址保持不变，可从「设置 → 更新 → 高级选项」查看。
- [UpdateService](../../apps/macos/wallpaper/Services/UpdateService.swift)检查版本并下载更新包，下载后可在 Finder 中查看。安装由用户完成。早期 Sparkle 与静默替换方案见[历史归档](../历史归档/README.md)。
- [主工作流](../../.github/workflows/build-dmg.yml)与[备用工作流](../../.github/workflows/build-dmg-back.yml)从构建后的应用读取版本号。更新清单前核对实际 Release 的版本、文件名、下载地址和文件元数据。旧版下载链接指向原仓库已发布的文件，不能只按新品牌批量替换。
- [本地构建](../../apps/macos/README.md)使用无签名配置。构建成功和 DMG 完整性检查不能替代分发签名、公证及安装验证。

## 升级后看不到素材

先在「设置 → 性能 → 监控与诊断」核对数据位置和日志。当前 Bundle ID 保持 `com.biliww.wallpaper`。[应用入口](../../apps/macos/wallpaper/wallpaperApp.swift)通过 [LegacyAppData](../../apps/macos/wallpaper/Services/LegacyAppData.swift)检查 SwiftData 默认位置和旧沙盒目录。默认库存在时优先使用，缺失时可复用旧容器中的数据库。不要根据历史笔记中的个人路径直接搬移或删除数据库。
