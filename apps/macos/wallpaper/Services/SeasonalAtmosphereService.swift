import AppKit // 非激活装饰窗口和系统通知
import ApplicationServices // 辅助功能授权
import Observation // 授权状态供设置界面观察

// SeasonalAtmosphereWindow：只承载小尺寸四季静态装饰，不获取焦点、不拦截鼠标。
@MainActor
final class SeasonalAtmosphereWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // init：使用普通应用之上的浮动层，系统菜单和 Dock 仍位于装饰之上。
    init() {
        super.init(contentRect: CGRect(origin: .zero, size: WindowScarfLayout.imageSize), styleMask: .borderless, backing: .buffered, defer: false)
        identifier = NSUserInterfaceItemIdentifier("windowScarf")
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .transient, .ignoresCycle, .fullScreenNone]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        hidesOnDeactivate = false
        canHide = false
        setAccessibilityElement(false)
        contentView = WindowScarfView(frame: CGRect(origin: .zero, size: WindowScarfLayout.imageSize))
    }
}

// SeasonalAtmosphereService：以系统事件驱动唯一的当前窗口装饰，按自动或手动季节切换缓存图像。
@MainActor
@Observable
final class SeasonalAtmosphereService {
    static let shared = SeasonalAtmosphereService()
    private(set) var hasAccessibilityPermission = false
    private(set) var currentSeason: WindowDecorationSeason = .winter
    private(set) var currentMode: SeasonalAtmosphereMode = .desktop
    private(set) var isEnabled = false

    // NotificationObservation：保存通知所属中心及令牌，以便退出时完整清理。
    private struct NotificationObservation {
        let center: NotificationCenter
        let token: NSObjectProtocol
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tracker: any FocusedWindowTracking
    @ObservationIgnored private let screens: () -> [CGRect]
    @ObservationIgnored private let currentDate: () -> Date
    @ObservationIgnored private let desktop: any DesktopAtmosphereUpdating
    @ObservationIgnored private var window: SeasonalAtmosphereWindow?
    @ObservationIgnored private var observations: [NotificationObservation] = []
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isTracking = false
    @ObservationIgnored private var isSuspended = false
    @ObservationIgnored private var isLocked = false
    @ObservationIgnored private var isSessionInactive = false

    // init：可注入独立偏好和窗口事件源，测试不需要修改系统辅助功能权限。
    init(defaults: UserDefaults = .standard, tracker: (any FocusedWindowTracking)? = nil, screens: @escaping () -> [CGRect] = { NSScreen.screens.map(\.visibleFrame) }, currentDate: @escaping () -> Date = { Date() }, desktop: (any DesktopAtmosphereUpdating)? = nil) {
        self.defaults = defaults
        self.tracker = tracker ?? FocusedWindowTracker()
        self.screens = screens
        self.currentDate = currentDate
        self.desktop = desktop ?? DesktopAtmosphereService.shared
    }

    // start：仅恢复开关和监听必要系统通知，未开启时不会访问其他应用窗口。
    func start() {
        guard !isStarted else { return }
        isStarted = true
        tracker.onChange = { [weak self] snapshot in self?.display(snapshot) }
        observe(UserDefaults.didChangeNotification, object: defaults) { $0.refreshSettings() }
        observe(NSApplication.didBecomeActiveNotification) { $0.refreshSettings() }
        observe(NSApplication.didChangeScreenParametersNotification) { $0.refreshEnvironment() }
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observe(name) { $0.refreshSettings() } // 只在日期/时区变化时解析自动季节，不添加定时轮询
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.activeSpaceDidChangeNotification, center: workspace) { $0.refreshEnvironment() }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            observe(name, center: workspace) {
                $0.isSuspended = true
                $0.hideDecoration()
            }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observe(name, center: workspace) {
                $0.isSuspended = false
                $0.refreshSettings()
            }
        }
        observe(NSWorkspace.sessionDidResignActiveNotification, center: workspace) {
            $0.isSessionInactive = true
            $0.hideDecoration()
        }
        observe(NSWorkspace.sessionDidBecomeActiveNotification, center: workspace) {
            $0.isSessionInactive = false
            $0.refreshSettings()
        }
        let distributed = DistributedNotificationCenter.default()
        observe(Notification.Name("com.apple.screenIsLocked"), center: distributed) {
            $0.isLocked = true
            $0.hideDecoration()
        }
        observe(Notification.Name("com.apple.screenIsUnlocked"), center: distributed) {
            $0.isLocked = false
            $0.refreshSettings()
        }
        refreshSettings()
    }

    // refreshSettings：权限确认或设置变化时调用，关闭即解除跨应用监听并释放装饰窗口。
    func refreshSettings() {
        currentMode = SeasonalAtmosphereMode.selection(in: defaults)
        isEnabled = defaults.bool(forKey: SeasonalAtmospherePreferences.enabledKey)
        hasAccessibilityPermission = currentMode == .window ? tracker.hasPermission : false
        let season = WindowDecorationSeason.selection(in: defaults).resolved(at: currentDate())
        if currentSeason != season {
            currentSeason = season
            (window?.contentView as? WindowScarfView)?.season = season
            if isTracking { LogCenter.log("[季节装饰] 切换为\(season.title)") }
        }
        guard isStarted else { return }
        desktop.configure(DesktopAtmosphereConfiguration(enabled: isEnabled && currentMode == .desktop, season: currentSeason, intensity: DesktopAtmosphereIntensity.selection(in: defaults)))
        guard isEnabled, currentMode == .window, hasAccessibilityPermission else {
            if isTracking {
                tracker.stop()
                isTracking = false
                LogCenter.log("[季节装饰] 已停止窗口跟随")
            }
            removeDecoration()
            return
        }
        if !isTracking {
            isTracking = true
            tracker.start()
            LogCenter.log("[季节装饰] 已开启，仅装饰当前窗口：\(currentSeason.title)")
        } else {
            tracker.refresh()
        }
    }

    // requestAccessibilityPermission：仅在用户点击授权按钮时显示系统授权入口。
    func requestAccessibilityPermission() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary // 对应 kAXTrustedCheckOptionPrompt 的稳定键值
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshSettings()
    }

    // stop：退出时取消全部监听，不改写用户保存的总开关。
    func stop() {
        guard isStarted else { return }
        isStarted = false
        tracker.stop()
        tracker.onChange = nil
        isTracking = false
        for observation in observations { observation.center.removeObserver(observation.token) }
        observations.removeAll()
        desktop.stop()
        removeDecoration()
        isSuspended = false
        isLocked = false
        isSessionInactive = false
    }

    // refreshEnvironment：屏幕和 Space 变化时校准一次，桌面模式不访问其他应用窗口。
    private func refreshEnvironment() {
        desktop.refresh()
        if isTracking { tracker.refresh() }
    }

    // observe：将异步系统通知转交主 actor，停用后排队的回调直接忽略。
    private func observe(_ name: Notification.Name, center: NotificationCenter = .default, object: Any? = nil, action: @escaping @MainActor @Sendable (SeasonalAtmosphereService) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isStarted else { return }
                action(self)
            }
        }
        observations.append(NotificationObservation(center: center, token: token))
    }

    // display：只有当前有效窗口才展示季节装饰，同一位置和季节不触发重绘或窗口排序。
    private func display(_ snapshot: FocusedWindowSnapshot?) {
        guard isStarted, isTracking, !isSuspended, !isLocked, !isSessionInactive,
              isEnabled, currentMode == .window, tracker.hasPermission,
              let snapshot, let placement = WindowScarfLayout.placement(for: snapshot.frame, screens: screens()) else {
            hideDecoration()
            return
        }
        if window == nil { window = SeasonalAtmosphereWindow() }
        guard let window else { return }
        if let view = window.contentView as? WindowScarfView {
            if view.season != currentSeason { view.season = currentSeason }
            view.placement = placement
        }
        if window.frame != placement.frame { window.setFrame(placement.frame, display: false) }
        if !window.isVisible { window.orderFrontRegardless() }
    }

    // hideDecoration：暂时没有合适的前台窗口时隐藏，保留小尺寸缓存供下次复用。
    private func hideDecoration() {
        if window?.isVisible == true { window?.orderOut(nil) }
    }

    // removeDecoration：总开关关闭时解除图片视图和窗口资源。
    private func removeDecoration() {
        window?.orderOut(nil)
        window?.contentView = nil
        window?.close()
        window = nil
    }
}
