# macOS 源码地图

[Xcode 工程配置](../../../apps/macos/wallpaper.xcodeproj/project.pbxproj)使用 Swift 6、默认 `MainActor`、最低 macOS 26.2，构建产物为 `YunYuWallpaper.app`。工程和 scheme 沿用 `wallpaper`。源码位于 [apps/macos/wallpaper/](../../../apps/macos/wallpaper/)，其中 `Models/` 定义数据与偏好，`Services/` 负责文件、播放和系统集成，`Views/` 负责 SwiftUI 页面与交互。

[应用入口](../../../apps/macos/wallpaper/wallpaperApp.swift)建立共享 SwiftData 容器、主窗口和菜单栏场景。[ContentView](../../../apps/macos/wallpaper/ContentView.swift)负责页面切换及应用壁纸请求。本地素材和规则模型见 [MediaModels](../../../apps/macos/wallpaper/Models/MediaModels.swift)。

## 应用标识与数据目录

[Debug 和 Release](../../../apps/macos/wallpaper.xcodeproj/project.pbxproj) 共用 `com.biliww.yunyuwallpaper` 和同一个本地库。[AppDataPaths](../../../apps/macos/wallpaper/Services/AppDataPaths.swift) 以用户 Library 为起点，支持测试注入临时目录。

- `Application Support/YunYuWallpaper/` 保存 SwiftData 的 `default.store` 及辅助文件、`MediaLibrary/`、`Logs/` 和桌面恢复记录 `seasonal-desktop-state.json`。首次启动创建专属目录，创建失败时保留错误，不搜索其他应用的数据库。
- `Caches/com.biliww.yunyuwallpaper/` 保存 `YunYuCatalog/`、`SeasonalPreview/` 和 `SeasonalDesktop/`。偏好使用新 Bundle ID 对应的系统默认域。
- 旧测试版的数据与偏好不迁入，也不由应用自动删除。诊断页仅展示当前 SwiftData 容器的实际路径。数据隔离与重开验证见[测试记录](../../知识库/跨端/2026-12-28_多端工程目录迁移.md#macos-测试版标识与本地数据隔离)。

## 从导入到桌面

1. 主窗口调用 `MediaImportService` 读取元数据，将素材写入共享 SwiftData 容器。画廊通过查询读取记录，缩略图与视频静态封面复用 [ThumbnailCache](../../../apps/macos/wallpaper/Services/ThumbnailCache.swift)。「发现」显示本地内容。进入「云屿图库」或浏览在线收藏时按需读取网络资源。
2. 手动设置图片时，`ContentView` 校验目标屏幕并取得文件访问权，停止视频后异步应用图片。请求标识防止旧任务回写当前状态，完成后释放文件访问权。
3. 视频由 `VideoWallpaperService` 持有文件访问权，按屏幕维护[播放会话](../../../apps/macos/wallpaper/Services/VideoWallpaperSession.swift)。[播放策略](../../../apps/macos/wallpaper/Services/VideoPlaybackPolicy.swift)与逐屏播放器分开，排查节能或恢复问题时分别检查暂停条件和会话生命周期。

## 本地分类与相册

[ContentView](../../../apps/macos/wallpaper/ContentView.swift) 持有当前分类。发现页「动态壁纸」跳转到「视频」，侧栏进入「我的壁纸」默认显示「全部壁纸」。[LibraryView](../../../apps/macos/wallpaper/Views/LibraryView.swift) 用 `LibraryCategory` 驱动分类栏和媒体类型筛选。切换分类时清空选择与预览焦点。收藏页仍使用来源栏及独立的类型菜单。

[AlbumsView](../../../apps/macos/wallpaper/Views/AlbumsView.swift) 在同一内容区按相册 ID 切换列表和详情，封面复用 [MediaThumbnailView](../../../apps/macos/wallpaper/Views/MediaThumbnailView.swift)。仅自动切换页使用三栏。[RuleScheduler](../../../apps/macos/wallpaper/Services/RuleScheduler.swift) 继续通过 `Rule.album` 读取 `Album.items`，分类切换不写入数据库。

## 云屿图库

- 主窗口持有[图库地址配置](../../../apps/macos/wallpaper/Services/YunYuCatalogConfiguration.swift)。[设置分组](../../../apps/macos/wallpaper/Views/YunYuCatalogSettingsSection.swift)确认后写入 `yunYuCatalogBaseURL`。根地址规范化后用于服务源标识。切换时取消旧 URLSession，按新来源重建图库与收藏视图，已下载的素材按内容复用。
- 正式图库的成品链接有效期为 600 秒。若带签名的请求返回 403，[下载服务](../../../apps/macos/wallpaper/Services/YunYuCatalogService.swift)按原作品 ID 重新请求详情。仅在用途、规格、摘要、大小和类型仍一致时重试一次，不持久化成品签名。

- [画廊入口与图片组件](../../../apps/macos/wallpaper/Views/YunYuGalleryView.swift)由侧栏和「发现」的在线入口打开。[推荐页与网格](../../../apps/macos/wallpaper/Views/YunYuRecommendations.swift)共用图库静态图片组件。推荐主图按需查询当前作品的预览或静态视频封面，失败时回退到缩略图。切换精选只响应手动操作。缩略图按最长边 640 像素采样并复用现有缓存，详情图上限 1600 像素，解码后的大图不常驻内存。视频只取静态封面。
- [连续预览](../../../apps/macos/wallpaper/Views/YunYuDetailView.swift)与[在线收藏页](../../../apps/macos/wallpaper/Views/LibraryView.swift)共用 [YunYuPreview](../../../apps/macos/wallpaper/Models/YunYuCatalog.swift) 的有序快照。弹窗保存索引、翻页方向与纯图模式，每张作品按标识创建独立子视图。切换时取消旧任务，重新核验详情、推荐规格和本地状态。传输中禁止切换。
- 首先读取内存缩略图与磁盘海报。详情请求只缓存静态海报地址，联网核验成功才展示操作。预览完成并停留 500 毫秒后，沿上次切图方向最多预取一张 640 像素缩略图，复用 [ThumbnailCache](../../../apps/macos/wallpaper/Services/ThumbnailCache.swift) 的 32 MiB 总预算。预取请求禁用受限与高成本网络。切图、开始传输和关闭窗口会取消预取。预览不会自动下载分发成品。
- [图库状态](../../../apps/macos/wallpaper/Services/YunYuCatalogStore.swift)由视图持有，在当前页面复用首页的分类和专题摘要。任务按请求序号取消，关键词等待 300 毫秒后提交，切换条件重新查第一页。分类目录、专题目录、当前作品列表分别保存游标。翻页按公开标识去重，失败保留已有作品并重试原操作。
- [接口模型](../../../apps/macos/wallpaper/Models/YunYuCatalog.swift)只解码[公开接口](../../API接口/README.md)所需字段。[请求与下载服务](../../../apps/macos/wallpaper/Services/YunYuCatalogService.swift)使用独立 URLSession 和 actor 处理桌面首页、分类、专题、搜索排序、详情、下载与校验。服务地址优先级和联调命令见[联调说明](../../../apps/macos/README.md)。
- 只下载选中的 `image` 或 `video`。分块校验大小与 SHA-256 后，ImageIO 检查图片，AVFoundation 检查视频。正式文件保存在现有素材库的 `YunYu/<sha256>/` 子目录。主 actor 复用现有 ModelContext，先按大小筛选，再核对标准路径，不新增 SwiftData 字段。打开图片详情和切换版本时检查同一摘要目录内的记录和文件，缺失可重新下载，损坏时保留原文件并提示校验错误。
- `YunYuDisplayTarget` 从主窗口取得目标屏幕和适配模式。详情读取屏幕逻辑尺寸乘以缩放系数的像素值，`recommendedVersion` 选择所有目标均无需放大的最小图片。适应模式按两轴缩放比例中较小者计算，其余模式按较大者计算。没有足够大的图片时选放大最少的一档。
- [详情下载状态](../../../apps/macos/wallpaper/Services/YunYuTransfer.swift)区分单独保存与一键设置。视图任务按请求编号取消，过期回调不能应用桌面。URLSession 任务创建时监听已接收字节数，按清单大小计算整数进度。用 Swift Synchronization 的 `Mutex` 保护观察令牌与百分比，结束时移除监听。校验并保存完成后，只有一键设置会回调主窗口的 `apply`。

## 在线收藏与浏览缓存

- [在线收藏模型](../../../apps/macos/wallpaper/Models/YunYuFavorite.swift)与本地素材共用应用专属的 SwiftData 容器，按服务源与作品标识唯一。新增模型由 SwiftData 轻量迁移，保留原有 `MediaItem.isFavorite`。收藏只保存标题、分类、缩略图地址、可用类型与收藏时间，不创建素材或上传用户数据。
- [收藏按钮与卡片](../../../apps/macos/wallpaper/Views/YunYuFavoriteViews.swift)复用页面的收藏键集合。[收藏页](../../../apps/macos/wallpaper/Views/LibraryView.swift)按当前服务源显示在线作品，网格及列表共享筛选和详情入口。文件删除、批量编辑和本地预览只针对本地记录。
- [磁盘缓存](../../../apps/macos/wallpaper/Services/YunYuDiskCache.swift)在独立 actor 中管理 `Library/Caches/<bundle id>/YunYuCatalog`。文件名使用完整请求 URL 的 SHA-256，搜索、分页、排序和不同来源分别缓存。文件头记录写入时间，访问顺序用于按最近使用淘汰。合计上限 200 MB，按文件分配量和实际长度中的较大者计算。
- 首页、作品列表和专题内作品缓存 5 分钟，分类及专题目录缓存 30 分钟。过期快照可先渲染，再由当前视图任务请求新数据。手动刷新绕过缓存。按内容地址缓存缩略图、海报预览地址和不超过 8 MB 的压缩预览。打开作品详情总是联网核验，成品只由下载流程写入素材目录。
- 清理时递增缓存序号，旧请求无法写回。仅清理符合命名规则的普通文件，保留符号链接、未知文件、收藏和已下载作品。[专项检查](../../../apps/macos/Tests/YunYuFavoriteChecks.swift)覆盖旧库升级、缓存淘汰和清理边界。

## 存储空间

[设置分组](../../../apps/macos/wallpaper/Views/StorageSettingsSection.swift)从当前 SwiftData 容器提取数据库 URL，交给 [StorageService](../../../apps/macos/wallpaper/Services/StorageService.swift) 在独立 actor 上统计。进入页面、手动刷新及清理后读取一次，离开时取消任务。管理壁纸通过主窗口切换到「我的壁纸」。

- 统计运行中的应用包、应用素材目录、当前数据库和辅助文件、偏好、桌面状态与合成图、日志、季节预览和应用网络缓存。统计范围排除旧标识的沙盒和素材目录。普通文件优先取分配大小，网络缓存取 `URLCache.currentDiskUsage`，另计云屿图库磁盘缓存。缺失目录按零处理，读取失败标记为部分统计。
- 清理网络与预览缓存时分别调用图库缓存和 `URLCache` 清理接口。季节预览与日志在 `SeasonalPreview` 和 `YunYuWallpaper/Logs` 内按生成规则逐项清理，保留当天日志。桌面合成图归入其他数据，继续由桌面服务按屏幕引用管理。详情见[检查记录](../../知识库/macOS/2026-11-26_设置与我的壁纸原生风格.md)。

## 按功能定位

| 场景 | 实现入口 | 维护要点 |
| --- | --- | --- |
| 导入和授权 | [MediaImportService](../../../apps/macos/wallpaper/Services/MediaImportService.swift)、[MediaAccessService](../../../apps/macos/wallpaper/Services/MediaAccessService.swift) | 文件访问失败时先核对授权与路径，避免重建素材库 |
| 发现和画廊 | [DiscoverView](../../../apps/macos/wallpaper/Views/DiscoverView.swift)、[LibraryView](../../../apps/macos/wallpaper/Views/LibraryView.swift)、[MediaThumbnailService](../../../apps/macos/wallpaper/Services/MediaThumbnailService.swift) | 列表复用静态封面和缓存，详情单独加载预览 |
| 图片与视频 | [WallpaperService](../../../apps/macos/wallpaper/Services/WallpaperService.swift)、[VideoWallpaperService](../../../apps/macos/wallpaper/Services/VideoWallpaperService.swift) | 换图、断屏与退出都要处理旧播放器和文件访问令牌 |
| 自动切换 | [RuleScheduler](../../../apps/macos/wallpaper/Services/RuleScheduler.swift) | 复用应用的数据容器，停止时取消调度和待处理任务 |
| 在线来源 | [Bing](../../../apps/macos/wallpaper/Services/BingWallpaperService.swift)、[Pexels](../../../apps/macos/wallpaper/Services/Pexels/) | 两种来源各自请求，不依赖自建图库 |
| 主窗口与诊断 | [WindowManager](../../../apps/macos/wallpaper/Services/WindowManager.swift)、[DiagnosticsView](../../../apps/macos/wallpaper/Views/DiagnosticsView.swift) | 以场景标识和注册实例识别主窗口，预览和诊断窗口彼此独立 |
| 季节装饰 | [SeasonalAtmosphereService](../../../apps/macos/wallpaper/Services/SeasonalAtmosphereService.swift)、[DesktopAtmosphereService](../../../apps/macos/wallpaper/Services/DesktopAtmosphereService.swift) | 图片静态合成与前台窗口装饰分别管理，关闭后清理状态 |

[独立检查源码](../../../apps/macos/Tests/) · [检查脚本](../../../apps/macos/scripts/) · [构建和专项检查](../../../apps/macos/AGENTS.md) · [按故障查知识库](../../知识库/README.md) · [安装、数据与更新](../../../deploy/macos/README.md)
