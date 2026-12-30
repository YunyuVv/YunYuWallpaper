# macOS 源码地图

[Xcode 工程配置](../../../apps/apple/YunYuWallpaper.xcodeproj/project.pbxproj)使用 Swift 6、默认 `MainActor`、最低 macOS 26.2，构建产物为 `YunYuWallpaper.app`。[统一工程](../../../apps/apple/README.md)使用 `YunYuWallpaperMac` Scheme，Swift 模块仍为 `wallpaper`，版本来自 [Version.xcconfig](../../../apps/apple/macOS/App/Version.xcconfig)。源码位于 [apps/apple/macOS/](../../../apps/apple/macOS/)，其中 `Models/` 定义数据与偏好，`App/` 负责启动和窗口，`Services/` 负责文件、缓存和在线服务，`WallpaperEngine/` 负责换图、视频播放和季节装饰，`MenuBar/`、`Settings/` 与 `Views/` 分别管理菜单栏、设置和主界面。

[应用入口](../../../apps/apple/macOS/App/wallpaperApp.swift)建立共享 SwiftData 容器、主窗口、系统设置与菜单栏场景。[ContentView](../../../apps/apple/macOS/Views/ContentView.swift)负责页面切换及应用壁纸请求。设置窗口通过 [WindowManager](../../../apps/apple/macOS/App/WindowManager.swift) 和共享的管理请求打开「我的壁纸」。[搜索命令](../../../apps/apple/macOS/App/WallpaperCommands.swift)仅在主窗口有焦点且未打开工作表时生效。优先调用 `NSSearchToolbarItem.beginSearchInteraction()`，发现、云屿图库和我的壁纸共用 `WallpaperSearchField`，收起时通过 `FocusedValues.wallpaperSearch` 显示并聚焦原生搜索框。本地素材和规则模型见 [MediaModels](../../../apps/apple/macOS/Models/MediaModels.swift)。

## 应用标识与数据目录

[Debug 和 Release](../../../apps/apple/YunYuWallpaper.xcodeproj/project.pbxproj) 共用 `com.biliww.yunyuwallpaper` 和同一个本地库。[AppDataPaths](../../../apps/apple/macOS/App/AppDataPaths.swift) 以用户 Library 为起点，支持测试注入临时目录。

- `Application Support/YunYuWallpaper/` 保存 SwiftData 的 `default.store` 及辅助文件、`MediaLibrary/`、`Logs/` 和桌面恢复记录 `seasonal-desktop-state.json`。首次启动创建专属目录，创建失败时保留错误，不搜索其他应用的数据库。
- `Caches/com.biliww.yunyuwallpaper/` 保存 `YunYuCatalog/`、`SeasonalPreview/` 和 `SeasonalDesktop/`。偏好使用新 Bundle ID 对应的系统默认域。
- 旧测试版的数据与偏好不迁入，也不由应用自动删除。诊断页仅展示当前 SwiftData 容器的实际路径。数据隔离与重开验证见[测试记录](../../知识库/跨端/2026-12-28_多端工程目录迁移.md#macos-测试版标识与本地数据隔离)。

## 从导入到桌面

1. 主窗口调用 `MediaImportService` 读取元数据，将素材写入共享 SwiftData 容器。画廊通过查询读取记录，缩略图与视频静态封面复用 [ThumbnailCache](../../../apps/apple/macOS/Services/ThumbnailCache.swift)。「发现」显示本地内容。进入「云屿图库」或浏览在线收藏时按需读取网络资源。
2. 主窗口、[菜单栏](../../../apps/apple/macOS/MenuBar/MenuBarActions.swift)和[自动规则](../../../apps/apple/macOS/WallpaperEngine/RuleScheduler.swift)共用 [WallpaperChanges](../../../apps/apple/macOS/WallpaperEngine/WallpaperChanges.swift) 和容器主上下文。换图时校验目标屏幕、持有文件访问权并阻止并发写入。图片应用完成后只撤下成功屏幕的视频。单屏目标断开时不扩大应用范围。
3. 视频由 `VideoWallpaperService` 持有文件访问权，按屏幕维护[播放会话](../../../apps/apple/macOS/WallpaperEngine/VideoWallpaperSession.swift)。[播放策略](../../../apps/apple/macOS/WallpaperEngine/VideoPlaybackPolicy.swift)与逐屏播放器分开，排查节能或恢复问题时分别检查暂停条件和会话生命周期。

## 换图记录与移除

- [桌面服务](../../../apps/apple/macOS/WallpaperEngine/DesktopAtmosphereService.swift)在一批操作开始时记录各屏原图，沿用版本和系统 URL 检查，逐屏回报应用成功。换图服务写入既有 `History` 和 `MediaItem.lastUsedAt`。历史保存失败单独提示，已完成的系统换图不会重试。随机候选在既定媒体类型内优先排除目标屏当前素材。
- [最近使用与换图提示](../../../apps/apple/macOS/Views/WallpaperHistoryView.swift)读取最近 200 条有效记录，按本地日历分组。系统撤销管理器与菜单栏共用一次性内存快照。快照保留原图、适配参数、视频素材标识、排除的屏幕及手动暂停状态。撤销前核对显示器、受影响屏幕的原图和播放状态，外部变化后放弃恢复。
- [素材移除](../../../apps/apple/macOS/Services/MediaRemoval.swift)在弹窗和执行时复核 ID、桌面使用情况及文件身份。仅允许将 `MediaLibrary` 根目录下没有书签且未被其他记录共享的普通文件移到废纸篓。保存前解除相册与历史的单向关联。移动或保存失败时回退本批操作，若无法移回则提示从访达恢复。诊断页仅清理经二次确认的缺失记录。
- [换图检查](../../../apps/apple/Tests/macOS/WallpaperChangeChecks.swift)随 `bash scripts/check-desktop-atmosphere.sh` 执行，使用临时数据库、模拟显示器与临时文件移动操作。界面快照见 `bash scripts/check-wallpaper-gallery.sh` 生成的 `history*` 和 `settings-*`。

## 主窗口导航

[ContentView](../../../apps/apple/macOS/Views/ContentView.swift) 在同一个 `NavigationStack` 内按 `MainDestination` 切换页面。[MainNavigation](../../../apps/apple/macOS/Views/MainNavigation.swift) 位于原生工具栏的 `.principal` 位置，包含四个常用页面和「更多」菜单。菜单按在线来源和桌面功能分组，设置通过 `SettingsLink` 打开独立窗口。窗口宽度跨过 900 点时才切换文字与图标。显示器菜单、搜索和导入沿用系统工具栏位置。由发现页通过 `WallpaperBehindToolbar` 报告标题栏下方是否有主图，通顶时使用深色半透明底，向下滚动、显示搜索结果或进入普通页面时只为选中项着色。

- [外观页](../../../apps/apple/macOS/Settings/AppearanceSettingsView.swift)与发现页右上角的按钮共享 `@AppStorage` 键 `mainSidebarLayout`。`MainLayout` 默认使用 `standard`，沉浸模式沿用偏好值 `compact`。两种模式共用导航、页面、预览和目标屏幕。切换时仅调整发现页主图高度和滚动位置，保留选中的素材。沿用 `sidebarSelectionStyle` 与 `themeColorHex` 控制选中样式。
- [自动切换](../../../apps/apple/macOS/Views/RulesView.swift)仅在页面内用 `HSplitView` 并排显示规则列表和详情。设置窗口保留自己的分类侧栏。

## 发现与桌面预览

- [发现页](../../../apps/apple/macOS/Views/DiscoverView.swift)在两种布局下都按顶部安全区增高主图或空库风景，翻页和收藏控件仍位于工具栏下。标准模式主图按可用高度的 64% 计算，再按宽度和高度上下限约束。沉浸模式占满首屏，下面的分区仍可滚动。标题栏背景由该页的 `toolbarBackgroundVisibility` 控制，保留原生搜索、导入和窗口操作。滚动只监听是否超过顶部阈值，切换背景时保持滚动区尺寸不变。显示搜索结果或开启减少透明度时沿用系统布局。
- [发现页](../../../apps/apple/macOS/Views/DiscoverView.swift)和「我的壁纸」的访达拖放复用文件导入流程，仅接受本地图片和影片文件。[主图请求](../../../apps/apple/macOS/Models/MediaThumbnailRequest.swift)按窗口尺寸和显示缩放分档，最长边限制为 2560 像素。主图只由当前视图持有，网格仍使用最长边 1024 像素的共享缓存。[后台采样](../../../apps/apple/macOS/Services/MediaThumbnailService.swift)比较主图底部两侧的明暗变化，标准模式据此选择标题位置，沉浸模式固定在左下方。
- [当前桌面](../../../apps/apple/macOS/Views/DesktopMenu.swift)按屏幕标识读取实际视频会话，或将当前桌面图片路径与本地素材匹配。季节合成图须与当前记录一致才回溯原图。应用激活、Space 切换、屏幕变化和壁纸事件触发刷新。不截屏，不为库外图片生成封面。
- [共享预览组件](../../../apps/apple/macOS/Views/WallpaperPreview.swift)包含主窗口持有的 `YunYuDisplayTarget`、显示器与适配选项、原图与桌面切换、模拟桌面和图片布局。[本地详情](../../../apps/apple/macOS/Views/MediaDetailView.swift)和在线详情共享目标，屏幕变更时更新屏幕列表，保留已断开的标识并禁止应用。预览控件不直接写入系统桌面。

## 本地分类与旧数据

[ContentView](../../../apps/apple/macOS/Views/ContentView.swift) 持有当前分类。发现页「动态壁纸」跳转到「视频」，从顶部导航进入「我的壁纸」默认显示「全部壁纸」。[LibraryView](../../../apps/apple/macOS/Views/LibraryView.swift) 用 `LibraryCategory` 驱动全部壁纸、图片和视频三个分类及媒体类型筛选。切换分类时清空选择与预览焦点。收藏页仍使用来源栏及独立的类型菜单。

相册管理页面和规则的相册选择器已撤下。保留 SwiftData 的 `Album` 模型、`Rule.album`、`ScreenProfile.preferredAlbum` 和已有素材关系，不迁移数据。[规则详情](../../../apps/apple/macOS/Views/RulesView.swift)只读显示旧规则绑定的素材来源。[RuleScheduler](../../../apps/apple/macOS/WallpaperEngine/RuleScheduler.swift) 继续通过 `Rule.album` 读取 `Album.items`，新规则使用符合条件的本地素材。

## 云屿图库

[共享源码](../../../apps/apple/Shared/README.md)由统一工程中的两个应用 Target 直接编译。macOS 默认读取桌面规格。[屏幕选版](../../../apps/apple/macOS/Models/YunYuDesktopVersion.swift)、[收藏类型筛选](../../../apps/apple/macOS/Models/YunYuFavoriteFilter.swift)与[导入本地素材库](../../../apps/apple/macOS/Services/YunYuImport.swift)只在本端执行。

- 主窗口和设置窗口共享应用持有的[图库地址配置](../../../apps/apple/Shared/Services/YunYuCatalogConfiguration.swift)。[设置分组](../../../apps/apple/macOS/Settings/YunYuCatalogSettingsSection.swift)确认后写入 `yunYuCatalogBaseURL`。根地址规范化后用于服务源标识。切换时取消旧 URLSession，按新来源重建图库与收藏视图，已下载的素材按内容复用。
- 正式图库的成品链接有效期为 600 秒。若带签名的请求返回 403，[下载服务](../../../apps/apple/Shared/Networking/YunYuCatalogService.swift)按原作品 ID 重新请求详情。仅在用途、规格、摘要、大小和类型仍一致时重试一次，不持久化成品签名。

- [画廊入口与图片组件](../../../apps/apple/macOS/Views/YunYuGalleryView.swift)由顶部导航和「发现」的在线入口打开。[推荐页与网格](../../../apps/apple/macOS/Views/YunYuRecommendations.swift)共用图库静态图片组件。推荐主图按需查询当前作品的预览或静态视频封面，失败时回退到缩略图。切换精选只响应手动操作。缩略图按最长边 640 像素采样并复用现有缓存，详情图上限 1600 像素，解码后的大图不常驻内存。视频只取静态封面。
- [图库列表](../../../apps/apple/macOS/Views/YunYuGalleryView.swift)在 macOS 端用 `MediaType` 对 [YunYuCatalogStore](../../../apps/apple/Shared/Gallery/YunYuCatalogStore.swift) 已加载的作品按 `hasImage`、`hasVideo` 筛选。图片、动态和全部共用分类、搜索、排序与游标。空结果有后续游标时自动补查最多两页，仍未匹配则提供手动续查。请求失败优先显示重试。切换媒体类型不清空已加载的作品，不改变公开接口或缓存键。
- [连续预览](../../../apps/apple/macOS/Views/YunYuDetailView.swift)与[在线收藏页](../../../apps/apple/macOS/Views/LibraryView.swift)共用 [YunYuPreview](../../../apps/apple/Shared/Models/YunYuCatalog.swift) 的有序快照。图库用筛选后的作品构造快照。从动态栏目进入的双版本作品通过 `preferVideo` 优先选中视频，用户手动选版优先。弹窗保存索引、翻页方向与纯图模式，每张作品按标识创建独立子视图。切换时取消旧任务，重新核验详情、推荐规格和本地状态。传输中禁止切换。
- 首先读取内存缩略图与磁盘海报。详情请求只缓存静态海报地址，联网核验成功才展示操作。预览完成并停留 500 毫秒后，沿上次切图方向最多预取一张 640 像素缩略图，复用 [ThumbnailCache](../../../apps/apple/macOS/Services/ThumbnailCache.swift) 的 32 MiB 总预算。预取请求禁用受限与高成本网络。切图、开始传输和关闭窗口会取消预取。预览不会自动下载分发成品。
- [图库状态](../../../apps/apple/Shared/Gallery/YunYuCatalogStore.swift)由视图持有，在当前页面复用首页的分类和专题摘要。任务按请求序号取消，关键词等待 300 毫秒后提交，切换条件重新查第一页。分类目录、专题目录、当前作品列表分别保存游标。翻页按公开标识去重，失败保留已有作品并重试原操作。
- 图库重试按钮和 ⌘R 共用入口。有失败请求时重试原操作，否则刷新当前条件。图库和收藏通过各自的环境值通知图片组件，只有加载失败的封面或已降级到缩略图的主图会递增请求序号，同一 URL 也能重试。详情单独重试核验或图像，下载与设置仍需用户操作。[离线检查](../../../apps/apple/Tests/macOS/YunYuPreviewChecks.swift)覆盖分类目录补载、分页失败与同址封面恢复。
- [接口模型](../../../apps/apple/Shared/Models/YunYuCatalog.swift)只解码[公开接口](../../API接口/README.md)所需字段。[请求与下载服务](../../../apps/apple/Shared/Networking/YunYuCatalogService.swift)使用独立 URLSession 和 actor 处理桌面首页、分类、专题、搜索排序、详情、下载与校验。服务地址优先级和联调命令见[联调说明](../../../apps/apple/macOS/README.md)。
- 只下载选中的 `image` 或 `video`。分块校验大小与 SHA-256 后，ImageIO 检查图片，AVFoundation 检查视频。正式文件保存在现有素材库的 `YunYu/<sha256>/` 子目录。主 actor 复用现有 ModelContext，先按大小筛选，再核对标准路径，不新增 SwiftData 字段。打开图片详情和切换版本时检查同一摘要目录内的记录和文件，缺失可重新下载，损坏时保留原文件并提示校验错误。
- `YunYuDisplayTarget` 从主窗口取得目标屏幕和适配模式。详情读取屏幕逻辑尺寸乘以缩放系数的像素值，`recommendedVersion` 选择所有目标均无需放大的最小图片。适应模式按两轴缩放比例中较小者计算，其余模式按较大者计算。没有足够大的图片时选放大最少的一档。
- [详情下载状态](../../../apps/apple/macOS/Services/YunYuTransfer.swift)区分单独保存与一键设置。视图任务按请求编号取消，过期回调不能应用桌面。URLSession 任务创建时监听已接收字节数，按清单大小计算整数进度。用 Swift Synchronization 的 `Mutex` 保护观察令牌与百分比，结束时移除监听。校验并保存完成后，只有一键设置会回调主窗口的 `apply`。

## 在线收藏与浏览缓存

- [在线收藏模型](../../../apps/apple/Shared/Models/YunYuFavorite.swift)与本地素材共用应用专属的 SwiftData 容器，按服务源与作品标识唯一。新增模型由 SwiftData 轻量迁移，保留原有 `MediaItem.isFavorite`。收藏只保存标题、分类、缩略图地址、可用类型与收藏时间，不创建素材或上传用户数据。
- [收藏按钮与卡片](../../../apps/apple/macOS/Views/YunYuFavoriteViews.swift)复用页面的收藏键集合。[收藏页](../../../apps/apple/macOS/Views/LibraryView.swift)按当前服务源显示在线作品，网格及列表共享筛选和详情入口。文件删除、批量编辑和本地预览只针对本地记录。
- [磁盘缓存](../../../apps/apple/Shared/Services/YunYuDiskCache.swift)在独立 actor 中管理 `Library/Caches/<bundle id>/YunYuCatalog`。文件名使用完整请求 URL 的 SHA-256，搜索、分页、排序和不同来源分别缓存。文件头记录写入时间，访问顺序用于按最近使用淘汰。合计上限 200 MB，按文件分配量和实际长度中的较大者计算。
- 首页、作品列表和专题内作品缓存 5 分钟，分类及专题目录缓存 30 分钟。过期快照可先渲染，再由当前视图任务请求新数据。手动刷新绕过缓存。按内容地址缓存缩略图、海报预览地址和不超过 8 MB 的压缩预览。打开作品详情总是联网核验，成品只由下载流程写入素材目录。
- 清理时递增缓存序号，旧请求无法写回。仅清理符合命名规则的普通文件，保留符号链接、未知文件、收藏和已下载作品。[专项检查](../../../apps/apple/Tests/macOS/YunYuFavoriteChecks.swift)覆盖旧库升级、缓存淘汰和清理边界。

## 独立设置窗口

[SettingsView](../../../apps/apple/macOS/Settings/SettingsView.swift) 在系统 `Settings` 场景中使用 `NavigationSplitView` 和原生分组表单。窗口默认 800 × 560 点，侧栏 180 点。切换分类只替换右侧表单，更新任务、弹窗和未保存的图库地址草稿留在窗口中。图库地址需确认后生效，更新地址仍使用 `updateFeedURL` 和原有默认清单。

- [外观设置](../../../apps/apple/macOS/Settings/AppearanceSettingsView.swift) 用本地风景绘制三种外观示例，沿用 `themeMode`、`themeColorHex` 和 `sidebarSelectionStyle`。主题模式和强调色由应用场景响应，不改变系统外观。
- 「视频与节能」保留两项播放偏好。「高级」在性能监控开启时采样，离开该分类后停止采样。「存储空间」按需读取磁盘用量，缩略图内存缓存单独清理。
- [画廊检查](../../../apps/apple/Tests/macOS/WallpaperGalleryChecks.swift) 用独立偏好域、内存模型和临时存储生成五个分类的浅色宽窗和深色窄窗快照。验证范围见[设置记录](../../知识库/macOS/2026-11-26_设置与我的壁纸原生风格.md)。

## 存储空间

[设置分组](../../../apps/apple/macOS/Settings/StorageSettingsSection.swift)从当前 SwiftData 容器提取数据库 URL，交给 [StorageService](../../../apps/apple/macOS/Services/StorageService.swift) 在独立 actor 上统计。进入页面、手动刷新及清理后读取一次，离开时取消任务。管理壁纸通过主窗口切换到「我的壁纸」。

- 统计运行中的应用包、应用素材目录、当前数据库和辅助文件、偏好、桌面状态与合成图、日志、季节预览和应用网络缓存。统计范围排除旧标识的沙盒和素材目录。普通文件优先取分配大小，网络缓存取 `URLCache.currentDiskUsage`，另计云屿图库磁盘缓存。缺失目录按零处理，读取失败标记为部分统计。
- 清理网络与预览缓存时分别调用图库缓存和 `URLCache` 清理接口。季节预览与日志在 `SeasonalPreview` 和 `YunYuWallpaper/Logs` 内按生成规则逐项清理，保留当天日志。桌面合成图归入其他数据，继续由桌面服务按屏幕引用管理。详情见[检查记录](../../知识库/macOS/2026-11-26_设置与我的壁纸原生风格.md)。

## 按功能定位

| 场景 | 实现入口 | 维护要点 |
| --- | --- | --- |
| 导入和授权 | [MediaImportService](../../../apps/apple/macOS/Services/MediaImportService.swift)、[MediaAccessService](../../../apps/apple/macOS/Services/MediaAccessService.swift) | 文件访问失败时先核对授权与路径，避免重建素材库 |
| 发现和画廊 | [DiscoverView](../../../apps/apple/macOS/Views/DiscoverView.swift)、[LibraryView](../../../apps/apple/macOS/Views/LibraryView.swift)、[MediaThumbnailService](../../../apps/apple/macOS/Services/MediaThumbnailService.swift) | 列表复用静态封面和缓存，详情单独加载预览 |
| 图片与视频 | [WallpaperService](../../../apps/apple/macOS/WallpaperEngine/WallpaperService.swift)、[VideoWallpaperService](../../../apps/apple/macOS/WallpaperEngine/VideoWallpaperService.swift) | 换图、断屏与退出都要处理旧播放器和文件访问令牌 |
| 自动切换 | [RuleScheduler](../../../apps/apple/macOS/WallpaperEngine/RuleScheduler.swift) | 复用应用的数据容器，停止时取消调度和待处理任务 |
| 在线来源 | [Bing](../../../apps/apple/macOS/Services/BingWallpaperService.swift)、[Pexels](../../../apps/apple/macOS/Services/Pexels/) | 两种来源各自请求，不依赖自建图库 |
| 主窗口与诊断 | [WindowManager](../../../apps/apple/macOS/App/WindowManager.swift)、[DiagnosticsView](../../../apps/apple/macOS/Settings/DiagnosticsView.swift) | 以场景标识和注册实例识别主窗口，预览和诊断窗口彼此独立 |
| 季节装饰 | [SeasonalAtmosphereService](../../../apps/apple/macOS/WallpaperEngine/SeasonalAtmosphereService.swift)、[DesktopAtmosphereService](../../../apps/apple/macOS/WallpaperEngine/DesktopAtmosphereService.swift) | 图片静态合成与前台窗口装饰分别管理，关闭后清理状态 |

[独立检查源码](../../../apps/apple/Tests/macOS/) · [检查脚本](../../../apps/apple/scripts/) · [构建和专项检查](../../../apps/apple/AGENTS.md) · [按故障查知识库](../../知识库/README.md) · [安装、数据与更新](../../../deploy/macos/README.md)
