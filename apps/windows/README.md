# Windows 客户端

Windows 10 2004 及以上 x64 桌面工程，使用 C#、.NET 10 和 WinUI 3。支持在线图库、收藏、下载、本地静态壁纸和单屏 MP4 动态壁纸。托盘和自动切换尚未实现。

详情页按 F11 进入沉浸预览，Esc 返回。动态作品先显示封面，点击「下载并预览」或「设为动态壁纸」才取视频成品。播放时可在标题栏暂停或停止。关闭窗口后视频结束，原来的系统壁纸继续显示。详见[产品设计](../../docs/产品设计/Windows/README.md)。

## 构建和验证

在 Windows 上使用 .NET 10 x64 SDK，可将 SDK 解压到 `apps/windows/build/dotnet/` 或使用 PATH 中的 dotnet。已验证 SDK 10.0.405。首次构建需连接 NuGet。从仓库根目录用 PowerShell 运行，每条命令使用独立进程。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File apps/windows/dev.ps1 test
powershell -NoProfile -ExecutionPolicy Bypass -File apps/windows/dev.ps1 live
powershell -NoProfile -ExecutionPolicy Bypass -File apps/windows/dev.ps1 publish
& .\apps\windows\build\win-x64\YunYuWallpaper.exe
```

- `test` 用临时文件和模拟桌面检查缓存、查询、屏幕选择、播放策略、重试条件和路径回读。`live` 只读枚举真实屏幕，从公开图库下载一张图片及首个可用视频到临时目录并验证。两者都不设置壁纸。
- 仅在允许临时改变主屏画面时运行 `powershell -NoProfile -ExecutionPolicy Bypass -File apps/windows/dev.ps1 video`。该检查在已登录的 Windows 桌面上播放约一分钟，记录静态、播放、暂停、继续和停止的进程 CPU、工作集和 GPU 引擎数据。使用临时目录并自动撤下图层，不改静态壁纸。它不在 CI 中执行。
- `publish` 生成自包含目录，分发时保留整个 `build/win-x64/`。SDK、缓存和构建产物不入库。实际更改桌面需明确选择「设为壁纸」。

## GitHub 自动构建

[Build Windows](../../.github/workflows/build-windows.yml) 在任意分支推送 Windows 工程、测试或构建脚本的改动时运行。共享图标 `apps/server/public/yunyu-128.png` 和工作流本身也会触发。仅改 Windows 目录下的 Markdown 或 `.gitignore` 时跳过。同一分支有更新的构建时会取消尚未完成的旧构建。

工作流在 Windows x64 上依次执行 `dev.ps1 test` 和 `dev.ps1 publish`，检查 EXE、运行时和界面资源后上传完整目录。不会运行 `live`、更改桌面或创建 GitHub Release。

在 GitHub 的 **Actions → Build Windows** 中选择成功的运行，从 **Artifacts** 下载 `YunYuWallpaper-win-x64-<运行编号>`，完整解压后运行 `YunYuWallpaper.exe`。产物保留 14 天。需要重新构建时可用 **Run workflow** 选择分支手动触发。

## 源码地图

- [工程依赖](YunYu/YunYu.csproj)和[应用入口](YunYu/App.xaml.cs)负责加载原生窗口。[主界面](YunYu/MainWindow.xaml)和[图库控制](YunYu/MainWindow.xaml.cs)负责筛选、搜索、分页和收藏展示。
- [公开图库](Core/Catalog.cs)按[接口契约](../../packages/api-contracts/openapi.yaml)请求桌面作品，下载前刷新详情。[本地图库](Core/Library.cs)在 `%LOCALAPPDATA%\YunYuWallpaper` 保存收藏、图片和离线索引，核对大小和 SHA-256 后才替换文件。签名地址不写入索引。
- [预览操作](YunYu/Viewer.cs)选择屏幕和规格，再调用[桌面服务](YunYu/Desktop.cs)。逐屏接口失败时的行为见[设置壁纸验证记录](../../docs/知识库/Windows/2026-12-30_静态壁纸设置与验证.md)。[独立检查](Checks/Program.cs)不依赖 WinUI 窗口。
- [播放控制](YunYu/Playback.cs)管理预览、手动暂停和[节电条件](Core/PlaybackPolicy.cs)。[桌面播放器](YunYu/VideoWallpaper.cs)用系统 MediaPlayer 和 Windows.UI.Composition 将静音视频表面交给[桌面图层](YunYu/DesktopLayer.cs)，无需 CPU 逐帧拷贝。Explorer 层级不受稳定 API 保证，识别失败时不覆盖桌面。[实机检查](Checks/VideoChecks.cs)与客户端使用同一个桌面播放类。
