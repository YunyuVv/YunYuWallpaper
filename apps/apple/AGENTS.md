# Apple 客户端开发指南

同时遵守[仓库开发指南](../../AGENTS.md)。以下源码路径和检查命令均以 `apps/apple/` 为当前目录。

## 1. 项目与技术栈

[统一工程](README.md)含两个应用 Target。目录和 Scheme 由 [project.yml](project.yml) 管理，移动文件后从当前目录执行 `xcodegen generate` 并复核生成结果。

- `YunYuWallpaperMobile` 在 [iOS/App](iOS/App/) 启动，支持 iPhone 和 iPad，最低系统版本 18.0。运行和测试见[移动端说明](iOS/README.md)。
- [Shared](Shared/README.md) 由两个应用直接编译，修改时同步验证两端，保留各自的模块名与存储配置。
- `YunYuWallpaperMac` 是 macOS 原生 SwiftUI 壁纸应用，支持图片与视频、多屏、素材库与相册、自动规则、Bing/Pexels、菜单栏和季节装饰。
- macOS 入口为 `macOS/App/wallpaperApp.swift`，导航见 `macOS/Views/ContentView.swift`。沿用 `Models / Services / Views`，优先复用原生框架和已有组件，不为小改动重构项目。
- macOS 使用 Swift 6、默认 `MainActor`、Approachable Concurrency、最低 macOS 26.2。涉及工程配置时核对 `YunYuWallpaper.xcodeproj/project.pbxproj`。
- macOS Debug 和 Release 均关闭 App Sandbox 以支持跨应用辅助功能，开启 Hardened Runtime。未经评估不改变这些配置或扩大权限。

## 2. 工程开发约定

- 开发前按第 4 节查阅相关文档并核对源码。遵循用户当前明确要求，保留未涉及的功能边界。
- 涉及 SwiftUI 时参考 `swiftui-expert-skill`。复杂视图拆成具名子视图，按需暴露操作或 Binding。
- 新增可观察服务优先用 `@Observable`，明确 actor 隔离。系统回调更新 UI 时回到 `MainActor`，不靠 `@unchecked Sendable` 或取消隔离绕过诊断。
- macOS 数据路径由 [AppDataPaths](macOS/App/AppDataPaths.swift) 统一生成。SwiftData 沿用应用专属目录下的共享容器。禁止跨 actor 或线程传递 `ModelContext` 和模型实例，传标识符或 `Sendable` 值。后台按需用独立上下文或 `ModelActor`。
- AVFoundation 异步加载元数据。服务、监听和异步任务须能停止并清理，防止重复启动及过期回调。关键操作、权限失败和错误记中文日志，高频路径不逐帧打印。
- 壁纸切换兼顾多屏、图片与视频切换及播放器释放。季节装饰保持静态，保留原图，旧请求不得覆盖外部换图。
- 保留主场景标识、应用级重开入口和原窗口代理行为。通过明确注册的主窗口操作，不从 `NSApp.windows` 任取窗口。

## 3. 构建与验证

移动端按[iOS 指南](iOS/README.md#构建与测试)测试。以下为 macOS 专项检查，代码改动优先运行本地 Debug 构建。此命令不验证分发签名或公证。

```bash
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMac -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath /tmp/wallpaper-build-check \
  CODE_SIGNING_ALLOWED=NO build
```

按改动范围选择检查，生成预览后查看图片。纯文档改动只需核对事实、路径和差异。

| 范围 | 命令 |
|---|---|
| 季节切换、窗口定位与跟随 | `bash scripts/check-seasonal-atmosphere.sh`，绘图预览追加 `--preview /tmp/wallpaper-four-season-previews` |
| 桌面合成、缓存和多屏恢复 | `bash scripts/check-desktop-atmosphere.sh --preview /tmp/wallpaper-desktop-previews` |
| 缩略图、视频封面和取消 | `bash scripts/check-media-thumbnails.sh --preview /tmp/wallpaper-library-style-previews` |
| 设置中的存储统计与清理 | 先执行上述 Debug 构建，再运行 `bash scripts/check-wallpaper-gallery.sh`，检查 `storage` 和 `storage-narrow` 快照 |
| 发现、画廊、在线布局和详情 | 先执行上述 Debug 构建，再运行 `bash scripts/check-wallpaper-gallery.sh`，云屿接口和导入另见[本机图库联调](macOS/README.md) |
| 视频壁纸、多屏暂停与资源释放 | `bash scripts/check-video-wallpaper.sh --preview /tmp/wallpaper-video-check-previews` |
| Bing 入口与图片回退 | `bash scripts/check-bing-wallpapers.sh`，默认离线 |
| 应用版本与更新提示 | 先执行上述 Debug 构建，再运行 `bash scripts/check-updates.sh`，离线对照应用包与仓库清单 |
| 主窗口启动、关闭与重开 | `bash scripts/check-main-window.sh` |

- 界面改动按需检查宽窄窗口、明暗模式和交互。真实拖动、全屏和辅助功能事件用季节脚本的 `--live`，仅在已解锁且检查程序已有权限时操作测试窗口。
- 构建失败先区分源码、工具链和权限问题。环境阻塞时可用 `xcrun swiftc -parse` 补查语法，明确说明跳过的构建或 GUI 检查。独立进程性能数据只代表该进程。
- 所有改动执行 `git diff --check`，另查新增文件内容和空白。检查通过后无新改动或疑点不重复全套测试。

## 4. 知识库读取与维护

移动端查[产品流程](../../docs/产品设计/iOS/README.md)和[源码地图](../../docs/技术架构/iOS/README.md)。macOS 先查[产品流程](../../docs/产品设计/macOS/README.md)和[源码地图](../../docs/技术架构/macOS/README.md)，再按任务读取下列记录。以现有代码和工程配置核实历史结论。新增或调整 macOS 专题时遵循仓库根目录的文档规范，更新 `docs/知识库/macOS/` 和[知识库索引](../../docs/知识库/README.md)。

- 季节装饰、桌面合成、窗口跟随及菜单栏标记见[四季静态桌面氛围](../../docs/知识库/macOS/2026-11-26_四季静态桌面氛围.md)。
- 设置、素材画廊、缩略图与视频封面见[设置与我的壁纸原生风格](../../docs/知识库/macOS/2026-11-26_设置与我的壁纸原生风格.md)。
- 视频播放、遮挡及重连见[视频壁纸节能与生命周期](../../docs/知识库/macOS/2026-12-28_视频壁纸节能与生命周期.md)。
- 主窗口生命周期见[主窗口启动与重开修复](../../docs/知识库/macOS/2026-11-26_主窗口启动与重开修复.md)。
- Bing 自动选择入口与回退见[Bing 壁纸网络入口](../../docs/知识库/macOS/2026-12-28_Bing壁纸网络入口.md)。
