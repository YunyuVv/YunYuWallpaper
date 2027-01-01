import AppKit // AppKit
import SwiftUI // SwiftUI 框架
import SwiftData // SwiftData 框架

// wallpaperApp：应用入口，配置 SwiftData 容器并启动界面
@main
struct wallpaperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("menuBarEnabled") private var menuBarEnabled = false // 菜单栏开关
    @AppStorage("dockIconHidden") private var dockIconHidden = false // Dock 图标隐藏
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.system // 主题色
    @AppStorage("themeMode") private var themeMode = "system" // 主题模式
    @State private var catalog = YunYuCatalogConfiguration()
    @State private var manageLibrary = false


    var sharedModelContainer: ModelContainer = { // 共享数据库容器
        let schema = Schema([ // 定义数据模型
            MediaItem.self, // 素材
            YunYuFavorite.self, // 云屿在线收藏
            Album.self, // 相册
            Rule.self, // 规则
            ScreenProfile.self, // 屏幕偏好
            History.self, // 历史记录
        ])
        do { // 捕获异常
            let storeURL = try AppDataPaths.current.prepareStore()
            let modelConfiguration = ModelConfiguration(schema: schema, url: storeURL)
            return try ModelContainer(for: schema, configurations: [modelConfiguration]) // 创建容器
        } catch {
            fatalError("Could not create ModelContainer: \(error)") // 失败直接崩溃
        }
    }()

    var body: some Scene { // 主场景
        Window(AppBrand.displayName, id: WindowManager.mainSceneID) { // 主窗口（单实例）
            ContentView(service: catalog.service, manageLibrary: $manageLibrary) // 主界面
                .background(MainWindowSceneBridge(onWindowReady: appDelegate.registerMainWindow))
                .tint(ThemeColor.color(from: themeColorHex)) // 应用主题色
                .preferredColorScheme(preferredScheme) // 应用主题模式
                .task { appDelegate.prepareRules(sharedModelContainer) }
                .onAppear { // 同步 Dock 图标状态
                    setDockIconHidden(dockIconHidden)
                }
                .onChange(of: dockIconHidden) { _, newValue in
                    setDockIconHidden(newValue)
                }
        }
        .modelContainer(sharedModelContainer) // 注入数据容器
        .defaultSize(width: 1200, height: 760) // 默认大小
        .windowResizability(.contentSize) // 可调整
        .restorationBehavior(.disabled) // 禁止恢复重复窗口
        .defaultLaunchBehavior(.presented) // 每次正常启动明确显示主场景
        .commands {
            MainWindowCommands()
            WallpaperCommands()
        } // 主窗口关闭后仍保留可创建场景的应用级入口

        Settings {
            SettingsView(catalog: catalog) {
                manageLibrary = true
                WindowManager.showMainWindow()
            }
            .tint(ThemeColor.color(from: themeColorHex))
            .preferredColorScheme(preferredScheme)
            .modelContainer(sharedModelContainer)
        }
        .defaultSize(width: 800, height: 560)
        .windowResizability(.contentSize)

        MenuBarExtra(isInserted: $menuBarEnabled) { // 菜单栏
            MenuBarContentView()
                .preferredColorScheme(preferredScheme)
        } label: {
            SeasonalMenuBarLabel()
        }
        .menuBarExtraStyle(.window)
        .modelContainer(sharedModelContainer) // 注入同一数据容器

        WindowGroup("监控与诊断", id: "diagnostics") {
            DiagnosticsView()
        }
        .modelContainer(sharedModelContainer)
        .defaultLaunchBehavior(.suppressed) // 诊断窗口只通过用户操作打开
    }

    private var preferredScheme: ColorScheme? { // 主题模式映射
        switch themeMode { // 判断模式
        case "light":
            return .light // 明亮
        case "dark":
            return .dark // 暗黑
        default:
            return nil // 跟随系统
        }
    }

    private func setDockIconHidden(_ hidden: Bool) {
        let policy: NSApplication.ActivationPolicy = hidden ? .accessory : .regular
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
        }
    }
}

// AppDelegate：管理应用启动与 Dock 重开，主窗口代理只作用于已明确注册的主场景。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var startupContainer: ModelContainer?
    private var launchedAtLogin: Bool?
    private var rulesStarted = false

    /// 窗口与系统启动事件的先后顺序不固定，两个条件都就绪才启动一次。
    func prepareRules(_ container: ModelContainer) {
        guard !rulesStarted else { return }
        startupContainer = container
        guard let launchedAtLogin else { return }
        rulesStarted = true
        RuleScheduler.shared.start(container: container, login: launchedAtLogin)
    }

    private var mainWindowDelegate: MainWindowDelegateProxy?
    private var rememberedMainCloseAction: MainCloseAction?

    // applicationShouldHandleReopen：Dock 点击可恢复隐藏窗口，也可重建已关闭的主场景。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        !WindowManager.showMainWindow() // 场景尚未注册时允许系统继续默认打开处理
    }

    // applicationDidFinishLaunching：普通启动显式请求主窗口，不依赖系统是否恢复上次窗口状态。
    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
            || event?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem)?.booleanValue == true
        if let startupContainer { prepareRules(startupContainer) }
        SeasonalAtmosphereService.shared.start() // 恢复当前窗口静态围巾开关
        DispatchQueue.main.async { WindowManager.showMainWindow() } // 启动时显式显示，早于建窗的请求由注册阶段接续
    }

    // applicationShouldTerminateAfterLastWindowClosed：主窗口关闭后保留壁纸和菜单栏服务，支持 Dock 重开。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // applicationWillTerminate：退出时销毁窗口装饰并停止跨应用跟随。
    func applicationWillTerminate(_ notification: Notification) {
        VideoWallpaperService.shared.stopAll()
        SeasonalAtmosphereService.shared.stop()
    }

    // registerMainWindow：只配置主场景窗口，保留预览、诊断、系统面板及 SwiftUI 自己的代理。
    func registerMainWindow(_ window: NSWindow) {
        if mainWindowDelegate?.window !== window || window.delegate !== mainWindowDelegate {
            let proxy = MainWindowDelegateProxy(window: window) { [weak self] window in
                self?.windowShouldClose(window) ?? true
            }
            mainWindowDelegate = proxy
            window.delegate = proxy
        }
        WindowManager.registerMainWindow(window)
    }

    private func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let action = rememberedMainCloseAction {
            return applyMainCloseAction(action, window: sender)
        }
        let alert = NSAlert()
        alert.messageText = "关闭窗口？"
        alert.informativeText = "你可以关闭窗口，或隐藏到菜单栏保持后台运行。"
        alert.addButton(withTitle: "隐藏到菜单栏")
        alert.addButton(withTitle: "关闭窗口")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            rememberedMainCloseAction = .hide
            return applyMainCloseAction(.hide, window: sender)
        case .alertSecondButtonReturn:
            rememberedMainCloseAction = .close
            return applyMainCloseAction(.close, window: sender)
        default:
            return false
        }
    }

    private func applyMainCloseAction(_ action: MainCloseAction, window: NSWindow) -> Bool {
        switch action {
        case .hide:
            window.orderOut(nil)
            return false
        case .close:
            return true
        }
    }
}

private enum MainCloseAction {
    case hide
    case close
}
