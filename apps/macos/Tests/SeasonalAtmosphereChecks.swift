import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

// LogCenter：独立检查只写标准输出，不操作用户应用日志。
enum LogCenter {
    enum Level { case warning, error }
    // log：打印检查所用服务的关键生命周期。
    static func log(_ message: String, level: Level? = nil) {
        FileHandle.standardOutput.write(Data("\(message)\n".utf8))
    }
}

// TestDesktopAtmosphereUpdater：只记录配置，不触碰系统壁纸或正式恢复文件。
@MainActor
final class TestDesktopAtmosphereUpdater: DesktopAtmosphereUpdating {
    var configuration: DesktopAtmosphereConfiguration?
    // configure：记录季节协调器下发的桌面配置。
    func configure(_ value: DesktopAtmosphereConfiguration) { configuration = value }
    // refresh：独立窗口检查不执行桌面刷新。
    func refresh() { }
    // stop：独立窗口检查没有桌面任务需要清理。
    func stop() { }
}

// TestWindowTracker：用可控的权限和窗口事件验证装饰，不申请系统权限。
@MainActor
final class TestWindowTracker: FocusedWindowTracking {
    var hasPermission = false
    var onChange: ((FocusedWindowSnapshot?) -> Void)?
    var snapshot: FocusedWindowSnapshot?
    private(set) var startCount = 0
    private(set) var refreshCount = 0
    private(set) var stopCount = 0

    // start：记录监听启动次数并发送当前快照。
    func start() { startCount += 1; onChange?(snapshot) }

    // refresh：模拟系统窗口变化，记录是否存在意外轮询。
    func refresh() { refreshCount += 1; onChange?(snapshot) }

    // stop：记录监听停止，不再持有任何系统对象。
    func stop() { stopCount += 1 }
}

// SeasonalAtmosphereChecks：验证四季静态装饰的季节、定位、开关、权限、资源及旧数据兼容。
@main
struct SeasonalAtmosphereChecks {
    // main：测试只使用独立偏好域和临时目录，退出时清理测试窗口和偏好。
    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let domain = "wallpaper.scarf.checks.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defaults.set(SeasonalAtmosphereMode.window.rawValue, forKey: SeasonalAtmosphereMode.preferenceKey)
        let tracker = TestWindowTracker()
        let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1080), CGRect(x: -1280, y: 0, width: 1280, height: 1024)]
        let service = SeasonalAtmosphereService(defaults: defaults, tracker: tracker, screens: { screens }, desktop: TestDesktopAtmosphereUpdater())
        defer {
            service.stop()
            defaults.removePersistentDomain(forName: domain)
        }
        try checkLegacyData()
        checkSeasons(defaults: defaults)
        checkLayout(screens: screens)
        checkDragSampling()
        try renderPreview()
        try await checkLifecycle(service: service, tracker: tracker, defaults: defaults)
        try await checkAutomaticSeasonUpdates(defaults: defaults, screens: screens)
        checkModeTransitions(defaults: defaults, screens: screens)
        if CommandLine.arguments.contains("--probe") { try await probeAccessibility() }
        if CommandLine.arguments.contains("--live") { try await checkRealWindowEvents(defaults: defaults) }
        print("四季窗口装饰：全部检查通过")
    }

    // checkModeTransitions：桌面模式无需 AX 权限或窗口监听，切换模式立即停止窗口资源。
    private static func checkModeTransitions(defaults: UserDefaults, screens: [CGRect]) {
        let tracker = TestWindowTracker()
        let desktop = TestDesktopAtmosphereUpdater()
        tracker.snapshot = FocusedWindowSnapshot(processID: 1, frame: CGRect(x: 100, y: 100, width: 900, height: 700))
        defaults.removeObject(forKey: SeasonalAtmosphereMode.preferenceKey)
        defaults.set(true, forKey: SeasonalAtmospherePreferences.enabledKey)
        let service = SeasonalAtmosphereService(defaults: defaults, tracker: tracker, screens: { screens }, desktop: desktop)
        service.start()
        precondition(service.currentMode == .desktop && desktop.configuration?.enabled == true)
        precondition(tracker.startCount == 0 && effectWindows.isEmpty, "桌面模式无需权限或窗口跟随")
        defaults.set(SeasonalAtmosphereMode.window.rawValue, forKey: SeasonalAtmosphereMode.preferenceKey)
        service.refreshSettings()
        precondition(desktop.configuration?.enabled == false && tracker.startCount == 0)
        tracker.hasPermission = true
        service.refreshSettings()
        precondition(tracker.startCount == 1 && effectWindows.count == 1)
        defaults.set(SeasonalAtmosphereMode.desktop.rawValue, forKey: SeasonalAtmosphereMode.preferenceKey)
        service.refreshSettings()
        precondition(tracker.stopCount == 1 && effectWindows.isEmpty && desktop.configuration?.enabled == true)
        service.stop()
        defaults.set(SeasonalAtmosphereMode.window.rawValue, forKey: SeasonalAtmosphereMode.preferenceKey)
    }

    // checkSeasons：覆盖全部月份、跨季边界、手动覆盖及非法旧偏好回退。
    private static func checkSeasons(defaults: UserDefaults) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let expected: [WindowDecorationSeason] = [.winter, .winter, .spring, .spring, .spring, .summer, .summer, .summer, .autumn, .autumn, .autumn, .winter]
        for month in 1...12 {
            let date = calendar.date(from: DateComponents(year: 2026, month: month, day: 1, hour: 0))!
            precondition(WindowDecorationSeason.automatic.resolved(at: date, calendar: calendar) == expected[month - 1])
            precondition(WindowDecorationSeason.spring.resolved(at: date, calendar: calendar) == .spring, "手动选择不能被月份覆盖")
            if [3, 6, 9, 12].contains(month) {
                precondition(WindowDecorationSeason.automatic.resolved(at: date.addingTimeInterval(-1), calendar: calendar) != expected[month - 1], "自动模式应在跨季边界切换")
            }
        }
        precondition(WindowDecorationSeason.selection(in: defaults) == .automatic, "新安装默认跟随季节")
        defaults.set("invalid", forKey: SeasonalAtmospherePreferences.seasonKey)
        precondition(WindowDecorationSeason.selection(in: defaults) == .automatic)
        defaults.set(WindowDecorationSeason.winter.rawValue, forKey: SeasonalAtmospherePreferences.seasonKey)
        precondition(WindowDecorationSeason.selection(in: defaults) == .winter)
    }

    // checkDragSampling：密集事件合并到每秒最多 60 次，松手尾帧不丢失，停止后不再响应事件。
    private static func checkDragSampling() {
        let follower = WindowDragFollower()
        var samples = 0
        var releases = 0
        follower.onGeometryChange = { samples += 1 }
        follower.onMouseReleased = { releases += 1 }
        follower.start()
        follower.sample(at: 1, isReleased: false)
        follower.sample(at: 1.001, isReleased: false)
        precondition(samples == 1 && follower.isDragging)
        follower.sample(at: 1.002, isReleased: true)
        precondition(samples == 2 && releases == 1 && !follower.isDragging)
        follower.sample(at: 1.1, isReleased: false, isMouseDrag: false)
        precondition(samples == 3 && !follower.isDragging, "程序移动和全屏缩放通知不应开启鼠标拖动状态")
        follower.stop()
        follower.sample(at: 2, isReleased: false)
        precondition(samples == 3 && !follower.isDragging)
    }

    // checkLayout：覆盖坐标原点、负坐标副屏、过小和屏幕外窗口。
    private static func checkLayout(screens: [CGRect]) {
        let ax = CGRect(x: 50, y: 100, width: 800, height: 500)
        precondition(WindowScarfLayout.appKitFrame(from: ax, mainScreenTop: 1080) == CGRect(x: 50, y: 480, width: 800, height: 500))
        let normal = CGRect(x: 100, y: 100, width: 1000, height: 700)
        let placement = WindowScarfLayout.placement(for: normal, screens: screens)!
        precondition(placement.frame.size == WindowScarfLayout.imageSize && placement.side == .right)
        let againstRight = CGRect(x: 900, y: 100, width: 1020, height: 700)
        let left = WindowScarfLayout.placement(for: againstRight, screens: screens)!
        precondition(left.side == .left, "靠右边缘应自动换到窗口左侧")
        let bothBlocked = CGRect(x: 0, y: 100, width: 1920, height: 700)
        precondition(WindowScarfLayout.placement(for: bothBlocked, screens: screens) == nil, "左右都没有空间时应隐藏，而不是遮挡窗口")
        let nearMenu = CGRect(x: 100, y: 500, width: 1000, height: 550)
        let menuPlacement = WindowScarfLayout.placement(for: nearMenu, screens: [CGRect(x: 0, y: 50, width: 1920, height: 1000)])!
        precondition(menuPlacement.frame.maxY <= 1050, "围巾不能进入菜单栏")
        for season in WindowDecorationSeason.seasons {
            checkProtectedPixels(placement: placement, season: season)
            checkProtectedPixels(placement: left, season: season)
            checkProtectedPixels(placement: menuPlacement, season: season)
        }
        precondition(WindowScarfLayout.decorationFrame(for: CGRect(x: -1200, y: 200, width: 800, height: 600), screens: screens) != nil)
        precondition(WindowScarfLayout.decorationFrame(for: CGRect(x: 0, y: 0, width: 150, height: 100), screens: screens) == nil)
        precondition(WindowScarfLayout.decorationFrame(for: CGRect(x: 5000, y: 100, width: 800, height: 600), screens: screens) == nil)
        precondition(WindowScarfLayout.decorationFrame(for: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 600), screens: screens) == nil)
        precondition(WindowScarfLayout.decorationFrame(for: normal, screens: []) == nil)
    }

    // checkProtectedPixels：实际渲染后检查保护区域完全透明，保证左右角按钮和窗口内容不被装饰盖住。
    private static func checkProtectedPixels(placement: WindowScarfPlacement, season: WindowDecorationSeason) {
        let size = WindowScarfLayout.imageSize
        let view = WindowScarfView(frame: CGRect(origin: .zero, size: size))
        view.placement = placement
        view.season = season
        let image = NSImage(size: size)
        image.lockFocus()
        view.draw(view.bounds)
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        var visiblePixels = 0
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                let point = CGPoint(x: (CGFloat(x) + 0.5) * size.width / CGFloat(bitmap.pixelsWide), y: size.height - (CGFloat(y) + 0.5) * size.height / CGFloat(bitmap.pixelsHigh))
                let alpha = bitmap.colorAt(x: x, y: y)!.alphaComponent
                if placement.protectedRect.insetBy(dx: 1, dy: 1).contains(point) {
                    precondition(alpha == 0, "窗口内容保护区不得存在\(season.title)或阴影像素")
                }
                if alpha > 0.5 { visiblePixels += 1 }
            }
        }
        precondition(visiblePixels > 150, "外侧\(season.title)仍应可见")
    }

    // checkLegacyData：验证旧偏好补充不覆盖新值，并且旧数据库保持原路径。
    private static func checkLegacyData() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("window-scarf-data-\(UUID().uuidString)", isDirectory: true)
        let domain = "wallpaper.scarf.migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            try? FileManager.default.removeItem(at: home)
        }
        let dataRoot = home.appendingPathComponent("Library/Containers/\(domain)/Data", isDirectory: true)
        let prefs = dataRoot.appendingPathComponent("Library/Preferences/\(domain).plist")
        try FileManager.default.createDirectory(at: prefs.deletingLastPathComponent(), withIntermediateDirectories: true)
        let values: [String: Any] = ["themeMode": "dark", SeasonalAtmospherePreferences.enabledKey: true]
        try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: prefs)
        defaults.set("light", forKey: "themeMode")
        LegacyAppData.restorePreferences(defaults: defaults, bundleID: domain, home: home)
        precondition(defaults.string(forKey: "themeMode") == "light")
        precondition(defaults.bool(forKey: SeasonalAtmospherePreferences.enabledKey))
        let current = home.appendingPathComponent("Library/Application Support/default.store")
        let legacy = dataRoot.appendingPathComponent("Library/Application Support/default.store")
        try FileManager.default.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("test-store".utf8).write(to: legacy)
        let selected = try LegacyAppData.storeURL(defaultURL: current, bundleID: domain, home: home)
        precondition(selected == legacy && FileManager.default.fileExists(atPath: legacy.path))
        try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("current-store".utf8).write(to: current)
        let selectedCurrent = try LegacyAppData.storeURL(defaultURL: current, bundleID: domain, home: home)
        precondition(selectedCurrent == current)
        let newStore = home.appendingPathComponent("Library/Application Support/new.store")
        let selectedNew = try LegacyAppData.storeURL(defaultURL: newStore, bundleID: domain, home: home)
        precondition(selectedNew == newStore)
    }

    // checkLifecycle：模拟焦点切换、移动、权限撤回、锁屏和关闭，验证始终只有一个静态窗口。
    private static func checkLifecycle(service: SeasonalAtmosphereService, tracker: TestWindowTracker, defaults: UserDefaults) async throws {
        service.start()
        precondition(effectWindows.isEmpty && tracker.startCount == 0)
        defaults.set(true, forKey: SeasonalAtmospherePreferences.enabledKey)
        service.refreshSettings()
        precondition(effectWindows.isEmpty && tracker.startCount == 0, "没有权限时不得开始跨应用跟踪")
        tracker.hasPermission = true
        tracker.snapshot = FocusedWindowSnapshot(processID: 1, frame: CGRect(x: 100, y: 100, width: 900, height: 700))
        service.refreshSettings()
        precondition(effectWindows.count == 1 && tracker.startCount == 1)
        let window = effectWindows[0]
        precondition(window.ignoresMouseEvents && !window.canBecomeKey && !window.canBecomeMain)
        precondition(window.contentView is WindowScarfView && window.frame.size == WindowScarfLayout.imageSize)
        service.start()
        precondition(tracker.startCount == 1 && effectWindows[0] === window)
        for season in WindowDecorationSeason.seasons {
            defaults.set(season.rawValue, forKey: SeasonalAtmospherePreferences.seasonKey)
            service.refreshSettings()
            precondition(service.currentSeason == season && (window.contentView as? WindowScarfView)?.season == season, "切换季节应立即更新同一装饰窗口")
            precondition(effectWindows.count == 1 && effectWindows[0] === window && tracker.startCount == 1)
        }
        defaults.set(WindowDecorationSeason.automatic.rawValue, forKey: SeasonalAtmospherePreferences.seasonKey)
        service.refreshSettings()
        precondition(service.currentSeason == WindowDecorationSeason.automatic.resolved())

        tracker.snapshot = FocusedWindowSnapshot(processID: 1, frame: CGRect(x: 900, y: 100, width: 1020, height: 700))
        tracker.refresh()
        precondition((window.contentView as? WindowScarfView)?.placement?.side == .left, "靠右边缘时应镜像显示在左侧")
        tracker.snapshot = FocusedWindowSnapshot(processID: 1, frame: CGRect(x: 0, y: 100, width: 1920, height: 700))
        tracker.refresh()
        precondition(effectWindows.isEmpty, "两侧没有空间时应隐藏装饰")

        tracker.snapshot = FocusedWindowSnapshot(processID: 2, frame: CGRect(x: -1000, y: 200, width: 800, height: 600))
        tracker.refresh()
        precondition(effectWindows.count == 1 && effectWindows[0] === window && window.frame.minX < 0, "切换窗口应复用唯一围巾")
        tracker.onChange?(nil)
        precondition(effectWindows.isEmpty, "没有普通焦点窗口时应隐藏")
        tracker.refresh()
        precondition(effectWindows.count == 1)

        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screenIsLocked"), object: nil, userInfo: nil, deliverImmediately: true)
        try await Task.sleep(for: .milliseconds(120))
        precondition(effectWindows.isEmpty, "锁屏应隐藏装饰")
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("com.apple.screenIsUnlocked"), object: nil, userInfo: nil, deliverImmediately: true)
        try await Task.sleep(for: .milliseconds(120))
        precondition(effectWindows.count == 1, "解锁应恢复当前窗口")

        let readsBefore = tracker.refreshCount
        let cpuBefore = cpuSeconds()
        let memoryBefore = memoryBytes()
        try await Task.sleep(for: .seconds(3))
        let cpuPercent = (cpuSeconds() - cpuBefore) / 3 * 100
        precondition(tracker.refreshCount == readsBefore, "静止时不得出现周期窗口查询")
        print(String(format: "独立静态装饰检查：3 秒空闲 CPU %.2f%%，进程内存 %.1f MB，期间无窗口轮询（开始内存 %.1f MB）", cpuPercent, Double(memoryBytes()) / 1048576, Double(memoryBefore) / 1048576))

        tracker.hasPermission = false
        service.refreshSettings()
        precondition(effectWindows.isEmpty && !service.hasAccessibilityPermission && tracker.stopCount == 1)
        tracker.hasPermission = true
        service.refreshSettings()
        try await Task.sleep(for: .milliseconds(100))
        precondition(effectWindows.count == 1)
        defaults.set(false, forKey: SeasonalAtmospherePreferences.enabledKey)
        try await Task.sleep(for: .milliseconds(100))
        precondition(effectWindows.isEmpty && tracker.stopCount == 2)
        precondition(window.contentView == nil, "关闭必须释放渲染视图")
        service.stop()
        defaults.set(true, forKey: SeasonalAtmospherePreferences.enabledKey)
        service.start()
        precondition(effectWindows.count == 1 && tracker.startCount == 3)
        service.stop()
        precondition(effectWindows.isEmpty && tracker.onChange == nil)
    }

    // effectWindows：仅统计当前进程仍在展示的围巾窗口。
    private static var effectWindows: [SeasonalAtmosphereWindow] {
        NSApp.windows.compactMap { $0 as? SeasonalAtmosphereWindow }.filter(\.isVisible)
    }

    // cpuSeconds：读取当前检查进程累计 CPU 时间，避免将等待时间算成 CPU 工作。
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    // memoryBytes：记录检查进程驻留内存，仅作此独立场景参考。
    private static func memoryBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }

    // checkAutomaticSeasonUpdates：模拟跨季日期通知，确认自动模式原位换季，手动选择不受系统时间变化影响。
    private static func checkAutomaticSeasonUpdates(defaults: UserDefaults, screens: [CGRect]) async throws {
        let calendar = Calendar.current
        var date = calendar.date(from: DateComponents(year: 2026, month: 2, day: 28, hour: 12))!
        let tracker = TestWindowTracker()
        tracker.hasPermission = true
        tracker.snapshot = FocusedWindowSnapshot(processID: 1, frame: CGRect(x: 100, y: 100, width: 900, height: 700))
        defaults.set(true, forKey: SeasonalAtmospherePreferences.enabledKey)
        defaults.set(WindowDecorationSeason.automatic.rawValue, forKey: SeasonalAtmospherePreferences.seasonKey)
        let service = SeasonalAtmosphereService(defaults: defaults, tracker: tracker, screens: { screens }, currentDate: { date }, desktop: TestDesktopAtmosphereUpdater())
        defer { service.stop() }
        service.start()
        precondition(service.currentSeason == .winter && effectWindows.count == 1)
        let window = effectWindows[0]
        for (month, season) in [(3, WindowDecorationSeason.spring), (6, .summer), (9, .autumn), (12, .winter)] {
            date = calendar.date(from: DateComponents(year: 2026, month: month, day: 1, hour: 12))!
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            try await Task.sleep(for: .milliseconds(120))
            precondition(service.currentSeason == season && (window.contentView as? WindowScarfView)?.season == season)
            precondition(effectWindows.count == 1 && effectWindows[0] === window && tracker.startCount == 1, "跨季应复用装饰窗口和跟随监听")
        }
        defaults.set(WindowDecorationSeason.spring.rawValue, forKey: SeasonalAtmospherePreferences.seasonKey)
        service.refreshSettings()
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.post(name: name, object: nil)
            try await Task.sleep(for: .milliseconds(120))
            precondition(service.currentSeason == .spring, "手动季节不能被系统时间通知覆盖")
        }
    }

    // renderPreview：检查四季缓存大小、透明角点及图片复用，可选输出实际裁剪的窗口预览。
    private static func renderPreview() throws {
        var directory: URL?
        if let index = CommandLine.arguments.firstIndex(of: "--preview"), CommandLine.arguments.indices.contains(index + 1) {
            directory = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory!, withIntermediateDirectories: true)
        }
        for season in WindowDecorationSeason.seasons {
            let image = WindowDecorationArtwork.image(for: season)
            precondition(image === WindowDecorationArtwork.image(for: season), "同一季节必须复用缓存图片")
            precondition(image.size == WindowScarfLayout.imageSize && image.representations.count == 1)
            let bitmap = image.representations[0] as! NSBitmapImageRep
            precondition(bitmap.pixelsWide == 336 && bitmap.pixelsHigh == 360)
            precondition(bitmap.bytesPerRow * bitmap.pixelsHigh < 512_000, "每季位图缓存应小于 500KB")
            for (x, y) in [(0, 0), (bitmap.pixelsWide - 1, 0), (0, bitmap.pixelsHigh - 1), (bitmap.pixelsWide - 1, bitmap.pixelsHigh - 1)] {
                precondition(bitmap.colorAt(x: x, y: y)!.alphaComponent == 0, "图片角点必须透明")
            }
            var coloredPixels = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 4) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 4) {
                    if bitmap.colorAt(x: x, y: y)!.alphaComponent > 0.5 { coloredPixels += 1 }
                }
            }
            precondition(coloredPixels > 100, "四季图案不得为空白或只有零星像素")
            print("\(season.title)：缓存 \(bitmap.bytesPerRow * bitmap.pixelsHigh) 字节，可见采样像素 \(coloredPixels)")
            if let directory {
                try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("\(season.rawValue).png"))
                try renderWindowPreview(season: season, directory: directory)
            }
        }
    }

    // renderWindowPreview：将实际装饰视图绘制到含标题栏按钮的示意窗口外缘，供四季视觉检查。
    private static func renderWindowPreview(season: WindowDecorationSeason, directory: URL) throws {
        let preview = NSImage(size: CGSize(width: 780, height: 520))
        preview.lockFocus()
        NSColor(red: 0.91, green: 0.92, blue: 0.94, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: 780, height: 520).fill()
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: CGRect(x: 65, y: 50, width: 620, height: 395), xRadius: 12, yRadius: 12).fill()
        for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            color.setFill()
            NSBezierPath(ovalIn: CGRect(x: 80 + index * 20, y: 421, width: 12, height: 12)).fill()
        }
        ("我的窗口" as NSString).draw(at: CGPoint(x: 330, y: 418), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor])
        ("搜索   ⋯ 操作" as NSString).draw(at: CGPoint(x: 575, y: 418), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        let previewWindow = CGRect(x: 65, y: 50, width: 620, height: 395)
        let placement = WindowScarfLayout.placement(for: previewWindow, screens: [CGRect(x: 0, y: 0, width: 780, height: 520)])!
        let scarfView = WindowScarfView(frame: CGRect(origin: .zero, size: WindowScarfLayout.imageSize))
        scarfView.placement = placement
        scarfView.season = season
        NSGraphicsContext.current!.cgContext.saveGState()
        NSGraphicsContext.current!.cgContext.translateBy(x: placement.frame.minX, y: placement.frame.minY)
        scarfView.draw(scarfView.bounds)
        NSGraphicsContext.current!.cgContext.restoreGState()
        preview.unlockFocus()
        let output = NSBitmapImageRep(data: preview.tiffRepresentation!)!
        try output.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("\(season.rawValue)-window.png"))
    }

    // probeAccessibility：只读取授权状态；有授权时验证真实 AX 事件源，不主动申请或修改系统权限。
    private static func probeAccessibility() async throws {
        let tracker = FocusedWindowTracker()
        print("当前检查程序辅助功能权限：\(tracker.hasPermission)")
        guard tracker.hasPermission else { return }
        tracker.onChange = { snapshot in
            print("真实前台窗口：\(snapshot == nil ? "无可装饰窗口" : "已取得坐标")")
        }
        tracker.start()
        try await Task.sleep(for: .milliseconds(200))
        tracker.stop()
    }

    // checkRealWindowEvents：启动独立测试应用验证真实 AX 事件，结束后恢复原前台应用。
    private static func checkRealWindowEvents(defaults: UserDefaults) async throws {
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.loginwindow" else {
            LogCenter.log("跳过真实窗口/拖动检查：当前 Mac 处于锁屏界面，需解锁后使用 --live 重跑")
            return
        }
        guard AXIsProcessTrusted(), let index = CommandLine.arguments.firstIndex(of: "--fixture"), CommandLine.arguments.indices.contains(index + 1) else {
            print("跳过真实窗口事件：当前检查程序未获得辅助功能权限或缺少测试应用")
            return
        }
        let original = NSWorkspace.shared.frontmostApplication
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[index + 1])
        try process.run()
        let tracker = FocusedWindowTracker()
        let service = SeasonalAtmosphereService(defaults: defaults, tracker: tracker, desktop: TestDesktopAtmosphereUpdater())
        defer {
            service.stop()
            sendFixtureCommand("quit", pid: process.processIdentifier)
            if process.isRunning { process.terminate() }
            original?.activate(options: [])
        }
        defaults.set(true, forKey: SeasonalAtmospherePreferences.enabledKey)
        service.start()
        try await Task.sleep(for: .milliseconds(500))
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != process.processIdentifier {
            NSRunningApplication(processIdentifier: process.processIdentifier)?.activate(options: [])
        }
        for _ in 0..<25 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier && effectWindows.count == 1 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        LogCenter.log("[拖动检查] 前台应用：\(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "未知")，测试运行：\(process.isRunning)，激活策略：\(NSRunningApplication(processIdentifier: process.processIdentifier)?.activationPolicy.rawValue ?? -1)")
        try require(NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier, "测试应用应位于前台")
        try require(effectWindows.count == 1, "真实窗口应显示围巾")
        let firstFrame = effectWindows[0].frame
        try await checkRealDragging()
        sendFixtureCommand("move", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(400))
        try require(effectWindows.count == 1 && effectWindows[0].frame != firstFrame, "移动测试窗口后围巾应收到 AX 通知并跟随")
        let moved = effectWindows[0].frame
        sendFixtureCommand("second", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(400))
        try require(effectWindows.count == 1 && effectWindows[0].frame != moved, "同应用焦点切换后围巾应跟随新窗口")
        sendFixtureCommand("minimize", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(700))
        try require(effectWindows.count <= 1, "最小化后不得重复创建围巾")
        sendFixtureCommand("restore", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(700))
        try require(effectWindows.count == 1, "真实测试窗口应显示唯一围巾")
        sendFixtureCommand("fullscreen", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(1500))
        try require(effectWindows.isEmpty, "真实全屏窗口不应显示围巾")
        sendFixtureCommand("fullscreen", pid: process.processIdentifier)
        try await Task.sleep(for: .milliseconds(1500))
        try require(effectWindows.count == 1, "退出全屏后应恢复当前窗口围巾")
        sendFixtureCommand("close", pid: process.processIdentifier)
        try await Task.sleep(for: .seconds(1))
        print("关闭检查：前台 PID \(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)，测试 PID \(process.processIdentifier)，装饰数 \(effectWindows.count)")
        try require(effectWindows.isEmpty, "关闭全部测试窗口后应隐藏围巾")
        print("真实 AX 窗口检查通过：移动、焦点切换、最小化/恢复、全屏/恢复、关闭")
    }

    // checkRealDragging：仅拖动本次测试窗口，验证松开鼠标之前围巾已经跟随，并恢复鼠标位置。
    private static func checkRealDragging() async throws {
        guard let window = effectWindows.first, let placement = (window.contentView as? WindowScarfView)?.placement,
              let main = NSScreen.screens.first,
              let originalMouse = CGEvent(source: nil)?.location else { return }
        let initialFrame = window.frame
        let target = placement.protectedRect.offsetBy(dx: placement.frame.minX, dy: placement.frame.minY).insetBy(dx: 2, dy: 2)
        let start = CGPoint(x: target.midX, y: main.frame.maxY - (target.maxY - 12)) // 使用实际标题栏坐标，左右换边和顶部裁剪不影响检查
        var position = start
        defer {
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: position, mouseButton: .left)?.post(tap: .cghidEventTap)
            CGWarpMouseCursorPosition(originalMouse)
        }
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: start, mouseButton: .left)?.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
        for step in 1...12 {
            position = CGPoint(x: start.x + CGFloat(step * 12), y: start.y + CGFloat(step * 3))
            CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: position, mouseButton: .left)?.post(tap: .cghidEventTap)
            try await Task.sleep(for: .milliseconds(35))
        }
        try require(window.frame.minX - initialFrame.minX > 90, "松开鼠标之前围巾必须实时跟随窗口移动")
        print("真实鼠标拖动检查通过：松开前围巾已移动 \(Int(window.frame.minX - initialFrame.minX)) 点")
    }

    // require：真实窗口测试使用抛错，确保失败时仍执行 defer 关闭测试应用。
    private static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw NSError(domain: "WindowScarfChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
    }

    // sendFixtureCommand：只向本次测试子进程发送控制其自有窗口的通知。
    private static func sendFixtureCommand(_ command: String, pid: pid_t) {
        DistributedNotificationCenter.default().postNotificationName(Notification.Name("wallpaper.scarf.fixture"), object: String(pid), userInfo: ["command": command], deliverImmediately: true)
    }
}
