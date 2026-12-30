# iPhone 与 iPad 源码地图

[通用应用](../../../apps/apple/iOS/README.md)采用 Swift 6、SwiftUI 和 SwiftData。最低 iOS / iPadOS 18，使用系统的 Tab、Observation 和共享下载器中的 Synchronization.Mutex。[统一工程](../../../apps/apple/README.md)中的 `YunYuWallpaperMobile` Target 覆盖两种设备，iPad 的窗口尺寸只决定导航布局。构建设置和仅添加照片的权限声明见 [project.yml](../../../apps/apple/project.yml)。

## 入口与职责

| 入口 | 主要调用和边界 |
| --- | --- |
| [Library.swift](../../../apps/apple/iOS/App/Library.swift) | 应用启动时创建收藏容器。MobileGallery 按物理设备创建本机和桌面两个服务，负责切换来源、栏目、收藏事务和当前详情 |
| [GalleryRoot.swift](../../../apps/apple/iOS/Views/GalleryRoot.swift) | 宽窗口用 NavigationSplitView，窄窗口用 TabView。窗口根部按目标与请求序号驱动加载。推荐、筛选与专题复用同一浏览状态，手动切换规格见 [TargetMenu](../../../apps/apple/iOS/Settings/TargetMenu.swift) |
| [Artwork.swift](../../../apps/apple/iOS/Views/Artwork.swift) | 首页横向精选、自适应网格、收藏分组与心形按钮。按需加载缩略图，精选优先显示较大的海报 |
| [WorkViewer.swift](../../../apps/apple/iOS/Views/WorkViewer.swift) | 按点击时的来源和列表顺序全屏查看。切换作品重建子视图，取消旧任务。复核在线详情后才显示可下载的成品 |
| [Download.swift](../../../apps/apple/iOS/PhotoLibrary/Download.swift) | 传输进度、取消、临时文件生命周期、PhotoKit 添加照片和 UIActivityViewController 系统分享 |
| [Apple 共享源码](../../../apps/apple/Shared/README.md) | 两端直接编译同一份接口模型、浏览状态、服务、缓存与收藏实现。macOS 的桌面控制和素材导入仍由 macOS 工程编译 |

## 请求与数据归属

1. 默认使用云屿公开图库。iPhone 和 iPad 分别请求 `phone` 和 `tablet`，用户可主动切换到 `desktop`。每次切换重建浏览状态，清除旧的搜索词、分类、专题和分页游标。搜索防抖 300 毫秒，异步响应同时检查任务取消和请求序号。
2. 共享服务使用无 Cookie 的 URLSession。公开目录按含目标和过滤条件的完整 URL 缓存，预览地址按设备区分。iOS 缓存位于应用沙盒 Caches/YunYuCatalog，容量上限 200 MB。过期列表可先显示旧快照再刷新。失败保留已有列表并允许重试，正常空列表提供手动切换入口。
3. SwiftData 在应用容器保存收藏快照。移动端使用服务根地址、目标和作品标识组合成唯一键，查询结果驱动列表和详情。写入失败回滚。无账号同步，移除收藏也不会删除系统相册中的成品。macOS 沿用原收藏键和存储路径。
4. 详情优先回显缩略图，联网读取最新发布状态和版本，海报按最大边 2048 像素取样。预览裁切只作用于界面。下载时按成品大小、SHA-256 和可解码性校验。签名链接返回 403 时，仅对相同版本、摘要、格式和长度刷新一次。失败或取消不会将未校验文件交给系统。
5. 相册仅按需申请 `.addOnly`，PhotoKit 异步完成后才标记成功。拒绝权限可转到设置或改用系统分享。每个预览使用独立的临时目录，同一文件在相册保存和分享间复用并重新校验，详情与分享结束后释放。系统强制终止时未释放的临时文件由沙盒管理。

## 验证入口

[单元测试](../../../apps/apple/Tests/iOS/GalleryTests.swift)使用临时缓存和 URLProtocol 模拟公开服务。[独立联网检查](../../../apps/apple/Tests/iOSFlow/GalleryFlowTests.swift)在专用模拟器中验证界面和系统交互。执行方式与设备限制见[运行说明](../../../apps/apple/iOS/README.md)，实测结果见[跨端验证](../../知识库/跨端/2026-12-30_Apple客户端共享图库与移动端验证.md)。
