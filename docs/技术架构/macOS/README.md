# macOS 源码地图

[应用入口](../../../apps/macos/wallpaper/wallpaperApp.swift)建立共享 SwiftData 容器、主窗口和菜单栏场景。[ContentView](../../../apps/macos/wallpaper/ContentView.swift)负责页面切换及应用壁纸请求。持久化模型集中在 [MediaModels](../../../apps/macos/wallpaper/Models/MediaModels.swift)。

| 场景 | 实现入口 | 维护要点 |
| --- | --- | --- |
| 导入和授权 | [MediaImportService](../../../apps/macos/wallpaper/Services/MediaImportService.swift)、[MediaAccessService](../../../apps/macos/wallpaper/Services/MediaAccessService.swift) | 文件访问失败时先核对授权与路径，避免重建素材库 |
| 发现和画廊 | [DiscoverView](../../../apps/macos/wallpaper/Views/DiscoverView.swift)、[LibraryView](../../../apps/macos/wallpaper/Views/LibraryView.swift)、[MediaThumbnailService](../../../apps/macos/wallpaper/Services/MediaThumbnailService.swift) | 列表复用静态封面和缓存，详情单独加载预览 |
| 图片与视频 | [WallpaperService](../../../apps/macos/wallpaper/Services/WallpaperService.swift)、[VideoWallpaperService](../../../apps/macos/wallpaper/Services/VideoWallpaperService.swift) | 换图、断屏与退出都要处理旧播放器和文件访问令牌 |
| 自动切换 | [RuleScheduler](../../../apps/macos/wallpaper/Services/RuleScheduler.swift) | 复用应用的数据容器，停止时取消调度和待处理任务 |
| 在线来源 | [Bing](../../../apps/macos/wallpaper/Services/BingWallpaperService.swift)、[Pexels](../../../apps/macos/wallpaper/Services/Pexels/) | 两种来源各自请求，不依赖自建图库 |
| 主窗口与诊断 | [WindowManager](../../../apps/macos/wallpaper/Services/WindowManager.swift)、[DiagnosticsView](../../../apps/macos/wallpaper/Views/DiagnosticsView.swift) | 以场景标识和注册实例识别主窗口，预览和诊断窗口彼此独立 |
| 季节装饰 | [SeasonalAtmosphereService](../../../apps/macos/wallpaper/Services/SeasonalAtmosphereService.swift)、[DesktopAtmosphereService](../../../apps/macos/wallpaper/Services/DesktopAtmosphereService.swift) | 图片静态合成与前台窗口装饰分别管理，关闭后清理状态 |

[构建和专项检查](../../../apps/macos/AGENTS.md) · [按故障查知识库](../../知识库/README.md) · [安装、数据与更新](../../部署运维/macOS安装与更新.md)
