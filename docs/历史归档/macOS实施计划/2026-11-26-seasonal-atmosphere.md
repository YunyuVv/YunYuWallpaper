# 四季桌面氛围实施计划

> 历史资料，保留当时的设计与取舍。当时的工程相对路径以 `apps/macos/` 为基准。参阅[当前实现](../../知识库/macOS/2026-11-26_四季静态桌面氛围.md)。

早期全屏粒子资源占用偏高，曾由[静态围巾](2026-11-26-window-scarf.md)替代。该粒子场景已移除。

> **For agentic workers:** 按当前用户已授权的范围，在本会话直接完成开发和验证；无需另行确认执行方式。

**Goal:** 提供可随时开启或关闭、记住设置的四季桌面氛围。

**Architecture:** 使用独立桌面窗口承载透明 SpriteKit 场景，窗口位于壁纸之上、桌面图标和普通应用之下。设置通过 AppStorage/UserDefaults 同步，由主 actor 服务管理多屏窗口和生命周期，关闭后移除窗口和计时器。

**Tech Stack:** Swift 6、SwiftUI、AppKit、SpriteKit、UserDefaults，macOS 26.2+。

## Global Constraints

- 新增类、方法使用中文注释，关键生命周期记录中文日志。
- 设置沿用现有玻璃容器和胶囊开关，仅展示必要控件。
- 默认关闭；自动季节按本地月份划分：3–5 月春、6–8 月夏、9–11 月秋、12–2 月冬；可手动覆盖。
- 春季花瓣、夏季白天树影/夜间萤火虫、秋季落叶、冬季飘雪和底部角落积雪。
- 提供轻柔/标准两档强度；首版不改变用户壁纸、不请求定位、不播放声音。
- 保留工作区已有修改，不自动提交或发布。

## Task 1: 配置和设置

**Files:** 新增 `wallpaper/Models/SeasonalAtmosphere.swift`、`wallpaper/Views/SeasonalAtmosphereSettingsView.swift`；修改 `wallpaper/Views/SettingsView.swift`。

**Interfaces:** `AtmosphereSeason.resolved(at:calendar:)` 解析自动季节；`SeasonalAtmospherePreferences` 统一键名；`SeasonalAtmosphereConfiguration` 表示实际渲染配置。

- [x] 建立自动/四季、强度枚举，未知存储值回退为自动和轻柔。
- [x] 设置中加入“四季氛围”：总开关、季节选择、强度选择；关闭时禁用细项。
- [x] 验证全部月份和季节边界、昼夜边界、持久化恢复和非法值回退。

## Task 2: 原生桌面效果与生命周期

**Files:** 新增 `wallpaper/Views/SeasonalAtmosphereScene.swift`、`wallpaper/Services/SeasonalAtmosphereService.swift`；修改 `wallpaper/wallpaperApp.swift`。

**Interfaces:** `SeasonalAtmosphereService.start()` 监听持久化设置，`stop()` 清理所有资源；`SeasonalAtmosphereScene(size:configuration:)` 创建对应季节效果。

- [x] 以程序绘制花瓣、落叶、雪花和发光点纹理，创建稀疏粒子场景；冬季增加角落积雪。
- [x] 实现透明、不可激活、不响应鼠标的桌面窗口，多屏各创建一个；使用 24fps 上限。
- [x] 监听显示器变化、空间切换、休眠/唤醒、锁屏、低电模式及减少动态效果设置。
- [x] 开启时才运行低频状态检查；桌面完全被遮挡时暂停 SpriteKit；关闭时销毁窗口和场景、停止计时器。
- [x] 应用启动恢复设置，退出清理；应用窗口代理忽略效果窗口。

## Task 3: 验证

**Files:** 新增 `Tests/SeasonalAtmosphereChecks.swift`、`scripts/check-seasonal-atmosphere.sh`。

- [x] 独立检查季节/昼夜边界及设置回退；用独立 UserDefaults 域验证开关即刻生效、重复开启不重复创建、关闭和退出清理。
- [x] 用独立测试程序验证场景结构、冬季积雪、减少动态效果及粒子资源，避免修改用户的实际壁纸和偏好。
- [x] 执行 `scripts/check-seasonal-atmosphere.sh`，预期所有检查通过。
- [x] 执行 `xcodebuild -project wallpaper.xcodeproj -scheme wallpaper -configuration Debug -destination 'platform=macOS' -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build`，预期 BUILD SUCCEEDED 且新增 Swift 代码无警告。
- [x] 记录验证结果和未覆盖的真实硬件交互。


## 验证结果（2026-11-26）

- `bash scripts/check-seasonal-atmosphere.sh` 通过；独立 Swift 6 检查以 warnings-as-errors 编译。
- 覆盖十二个月、跨季节边界、手动覆盖、非法偏好回退、夏季昼夜边界、减少动态效果和大屏粒子上限。
- 在当前两块真实屏幕上验证开启、重复启动、季节切换、休眠通知暂停、服务重启恢复、关闭移除窗口及卸载场景、停止后不再响应偏好通知。
- 使用真实 SpriteKit 渲染并检查春、夏日、夏夜、秋、冬五张预览；输出位于 `/tmp/wallpaper-atmosphere-previews/`，不纳入产品资源。
- macOS Debug 构建成功，新增 Swift 源码无警告；仅有项目原有 AppIntents 元数据跳过提示。
- `git diff --check` 通过。
- 尚未执行真实锁屏、显示器热插拔、系统低电模式切换和长时间能耗测量；这些场景已接入系统通知，不能将通知级检查视为真实硬件验收。
- 总开关默认关闭，入口为“设置 → 四季氛围”。自动按本地月份切换；可手动选择冬季体验飘雪。
