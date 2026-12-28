# 主窗口启动与重开修复

## 问题和原因

用户反馈 Xcode 编译运行后偶发只有 Dock 图标，没有主窗口。旧实现主动禁止系统默认打开未命名窗口；Dock 重开只扫描已有窗口，窗口未建立时不创建场景。窗口扫描依赖标题，且 AppDelegate 会替换全部窗口的原始代理，影响 SwiftUI 主场景和预览窗口生命周期。

独立测试还发现：SwiftUI 有时复用关闭前的 NSWindow/视图，打开后视图挂载回调不一定再执行；仅从主窗口中保存 openWindow 也无法处理冷启动没有窗口的情况。

## 最终实现

- 主 Window 显式使用 `.defaultLaunchBehavior(.presented)`，诊断 WindowGroup 使用 `.suppressed`。
- 去除禁止系统默认创建窗口的两个 untitled-file 回调，启动完成后显式请求展示主窗口。
- `MainWindowCommands` 在应用级菜单提供真正的 OpenWindowAction，即使主窗口不存在也可请求单实例主场景；新增“显示主窗口”命令，快捷键 Cmd+0。
- `MainWindowSceneBridge` 注册实际主场景 NSWindow，重获焦点时补做注册；保持 SwiftUI 原生标识，不重写 identifier。
- WindowManager 优先用明确注册实例；异步注册尚未返回时，仅匹配原生 `main` 标识且已显示/最小化的窗口；不按标题判断，不复用已关闭的无效窗口。
- 显示时取消隐藏和最小化、置前；显示器移除后窗口处于屏幕外时移回当前可见区域。
- `MainWindowDelegateProxy` 只拦截主窗口关闭选择，其他 NSWindowDelegate 消息转发给 SwiftUI 原始代理；不再覆盖预览、诊断和其他窗口代理，不全局改写 isReleasedWhenClosed。
- AppDelegate 明确允许最后一个主窗口关闭后继续运行，以便保持壁纸和菜单栏功能及 Dock 重开。

## 验证

`bash scripts/check-main-window.sh` 使用独立 SwiftUI 应用，不启动正式 wallpaper、不加载用户素材库，也不改变用户偏好。脚本以 Swift 6 和 warnings-as-errors 编译，分别测试 Launch Services 正常打开和直接执行二进制的两种启动方式。

每种启动覆盖：

- 冷启动主窗口展示，诊断窗口不自动弹出；
- 同名 Bing 预览不能误认成主窗口；
- 隐藏、最小化、屏幕外位置恢复；
- 原始代理移动/关闭事件转发；
- 连续 3 轮关闭重开，每轮发出 3 次打开请求，保持唯一主窗口。

最终两条路径均通过。直接执行测试二进制时系统仍输出一次 sandbox extension 提示，但测试场景正常显示并全部通过。

完整 macOS Debug 构建成功，无本次新增 Swift 警告。仅保留项目已有 AppIntents 元数据跳过提示。没有提交或发布修改。

实际用户 Xcode Scheme 的运行配置与正式数据加载未改变，本次通过独立真实 SwiftUI 场景验证生命周期，不能保证覆盖所有第三方桌面管理器或系统状态组合。
