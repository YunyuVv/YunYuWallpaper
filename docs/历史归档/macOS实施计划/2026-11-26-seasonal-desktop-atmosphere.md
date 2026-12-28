# 四季静态桌面氛围实施计划

> 历史资料，保留当时的设计与取舍。当时的工程相对路径以 `apps/macos/` 为基准。参阅[当前实现](../../知识库/macOS/2026-11-26_四季静态桌面氛围.md)。

**Goal:** 在独立“季节装饰”页增加低干扰桌面模式，将四季图案一次合成到图片壁纸中，配合现有菜单栏季节标记，平时不增加绘制循环或窗口跟随。

**Architecture:** 主 actor 协调系统壁纸、设置和恢复；独立 actor 使用 ImageIO/CoreGraphics 缩采样、合成及磁盘缓存，只接收 Sendable 值。所有图片壁纸入口统一走异步 WallpaperService，原图和原显示选项保留，设置或来源变化取消过期请求。保留现有窗口装饰，桌面模式停用 AX 跟随。

**Tech Stack:** Swift 6、SwiftUI、AppKit、ImageIO、CoreGraphics、CryptoKit、UserDefaults。

## Global Constraints

- Swift 6，默认 MainActor，最低 macOS 26.2。
- 首版仅合成图片壁纸，不添加视频叠加、全屏透明窗口、动画或 Timer。
- 总开关沿用旧键；新增表现方式默认桌面，强度默认轻微，自动季节沿用原有月份和日期通知。
- 新增类型和方法有中文注释；页面仅含必要控件、状态和预览。
- 不修改用户原图、正式测试壁纸或系统权限，不提交、不发布；保留所有已有工作区改动。
- 用户已要求开发，在当前会话逐项实现，不停在计划审批或执行方式选择。

## Task 1: 模式与静态合成缓存

**Files:** 新建 `wallpaper/Models/DesktopAtmosphereModels.swift`、`wallpaper/Services/DesktopWallpaperRenderer.swift`、`wallpaper/Services/DesktopSeasonArtwork.swift`；更新 `WindowDecorationSeason.swift` 的值类型并发约定。

**Interfaces:** 模式 `SeasonalAtmosphereMode.desktop/window`；强度 `DesktopAtmosphereIntensity.subtle/standard`；屏幕、来源、显示选项、配置均为 Codable/Sendable 值；`DesktopWallpaperRenderer.render(source:display:season:intensity:) async throws -> URL`。

- [x] 加入模式、强度、屏幕尺寸和可用区域、原图片 URL 与显示选项等模型。
- [x] 用 ImageIO 缩采样源图，按填充/适应/拉伸/居中/平铺生成屏幕比例静态 JPEG；限制生成像素数量，释放中间位图。
- [x] 绘制左下方少量樱花、竹叶、枫叶和霜花，避开菜单栏与 Dock 占用区域；强度只改变静态图案。
- [x] 缓存键包含源文件路径、修改时间、大小、屏幕几何、季节、强度和渲染版本；复用相同输出，并按数量和字节清理未使用缓存，保护正在显示的文件。

## Task 2: 系统壁纸协调和安全恢复

**Files:** 新建 `wallpaper/Services/DesktopAtmosphereService.swift`；更新 `WallpaperService.swift`、`SeasonalAtmosphereService.swift`。

**Interfaces:** 注入 `DesktopWallpaperAccess` 系统后端；主 actor 的 `configure` 处理偏好，`applyImage(url:to:fitMode:) async throws` 处理用户选择；通过源 URL 和实际应用 URL 判断是否仍拥有当前壁纸。

- [x] 原壁纸与显示选项写入独立恢复记录，显示缓存前先保存来源，不将合成图片作为下次的原图。
- [x] 按屏幕串行生成，使用请求版本和取消标记，确保快速切季节、关闭或切壁纸时旧结果不能覆盖新状态。
- [x] 关闭/切回窗口模式时只恢复仍显示本功能图片的屏幕；外部已换壁纸时不覆盖用户选择。
- [x] 监听设置、日期、屏幕及 Space 变化；相同设置和相同输出不重生成，空闲无周期查询。
- [x] 桌面模式停止现有窗口跟随；窗口模式保留原权限、镜像、裁剪和生命周期行为。

## Task 3: 统一入口及设置界面

**Files:** 更新 `ContentView.swift`、`RuleScheduler.swift`、`MenuBarActions.swift`、`SeasonalAtmosphereSettingsView.swift`、`wallpaperApp.swift`；新建桌面预览及菜单栏标签视图。

- [x] 手动设置、规则和随机壁纸等待异步应用完成，安全访问令牌在合成期间有效，失败准确回报。
- [x] 设置页增加桌面/窗口表现方式及轻微/标准强度；桌面预览使用实际合成图，桌面模式不显示 AX 授权入口。
- [x] 菜单栏复用原位置，启用时显示静态季节符号，停用时恢复原标记，不强制开启菜单栏。
- [x] 视频壁纸保持原行为，页面用必要状态说明图片模式范围，切换视频后不误恢复旧图片覆盖状态。

## Task 4: 验证与知识沉淀

**Files:** 新建 `Tests/DesktopAtmosphereChecks.swift`、`scripts/check-desktop-atmosphere.sh`；按新默认模式更新已有装饰检查；更新 AGENTS.md 和 [四季静态桌面氛围](../../知识库/macOS/2026-11-26_四季静态桌面氛围.md)。

- [x] 独立后端覆盖开启/关闭恢复、外部换壁纸不覆盖、多屏、重启恢复、重复合成防护和过期请求。
- [x] 实际图像验证四季非空、输出尺寸、五种适配、缓存命中与限制；记录首次生成、缓存命中和空闲 CPU/内存，只报告独立场景数据。
- [x] 执行 `bash scripts/check-desktop-atmosphere.sh --preview /tmp/wallpaper-desktop-previews`，查看四季实际预览；执行原窗口装饰检查。
- [x] 完整 Debug 构建并执行 `git diff --check`；记录已通过验证与真实系统壁纸测试的限制。

## 完成结果

完整 Debug 构建、桌面独立检查及窗口模式回归检查通过。已查看四季合成与宽窄页面快照；离屏动态颜色和真实系统壁纸行为的验证限制，以及性能采样范围已记录到 [四季静态桌面氛围](../../知识库/macOS/2026-11-26_四季静态桌面氛围.md)。没有提交、发布或更换用户实际壁纸。
