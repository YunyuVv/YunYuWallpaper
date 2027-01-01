import AppKit
import SwiftUI

// LogCenter：独立窗口检查只写标准输出，不读取或写入正式应用数据。
enum LogCenter {
    // log：记录主窗口打开和重建行为，供检查脚本保存结果。
    static func log(_ message: String) {
        FileHandle.standardOutput.write(Data("\(message)\n".utf8))
    }
}

// MainWindowLaunchChecks：用真实 SwiftUI Window 验证主窗口冷启动、关闭重建和隐藏恢复。
@main
struct MainWindowLaunchChecks: App {
    @NSApplicationDelegateAdaptor(LaunchCheckDelegate.self) private var delegate

    var body: some Scene {
        Window("主窗口启动检查", id: WindowManager.mainSceneID) {
            Text("独立主窗口生命周期检查")
                .frame(minWidth: 600, minHeight: 400)
                .background(MainWindowSceneBridge(onWindowReady: delegate.register))
        }
        .defaultSize(width: 720, height: 480)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.presented)
        .commands { MainWindowCommands() }

        WindowGroup(WindowManager.diagnosticsTitle, id: "diagnostics") {
            Text("诊断窗口不应在启动时出现")
        }
        .defaultLaunchBehavior(.suppressed)
    }
}

// OriginalWindowDelegate：验证代理转发，不使已有系统窗口行为因关闭拦截而丢失。
@MainActor
private final class OriginalWindowDelegate: NSObject, NSWindowDelegate {
    private(set) var closeCount = 0
    private(set) var moveCount = 0

    // windowWillClose：记录关闭事件是否交回原始代理。
    func windowWillClose(_ notification: Notification) { closeCount += 1 }

    // windowDidMove：作为未拦截的方法，确认 Objective-C 转发仍能接收窗口事件。
    func windowDidMove(_ notification: Notification) { moveCount += 1 }
}

// LaunchCheckDelegate：只操作独立检查进程的测试窗口，失败也会关闭测试应用并恢复前台应用。
@MainActor
final class LaunchCheckDelegate: NSObject, NSApplicationDelegate {
    private var proxy: MainWindowDelegateProxy?
    private let previousApplication = NSWorkspace.shared.frontmostApplication

    // applicationDidFinishLaunching：模拟正式应用主动请求主窗口，也覆盖建窗尚未就绪的情况。
    func applicationDidFinishLaunching(_ notification: Notification) {
        WindowManager.showMainWindow()
        Task { @MainActor in
            do {
                try await runChecks()
                LogCenter.log("主窗口检查：全部通过")
                finish(code: 0)
            } catch {
                LogCenter.log("主窗口检查失败：\(error.localizedDescription)")
                for window in NSApp.windows {
                    LogCenter.log("[检查窗口] title=\(window.title)，id=\(window.identifier?.rawValue ?? "nil")，visible=\(window.isVisible)，number=\(window.windowNumber)")
                }
                finish(code: 1)
            }
        }
    }

    // applicationShouldTerminateAfterLastWindowClosed：检查程序要在关闭后继续验证场景重建。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // register：使用正式代码的代理和场景注册，关闭确认在独立检查中直接允许。
    func register(_ window: NSWindow) {
        if proxy?.window !== window || window.delegate !== proxy {
            proxy = MainWindowDelegateProxy(window: window, shouldClose: { _ in true })
            window.delegate = proxy
        }
        WindowManager.registerMainWindow(window)
    }

    // runChecks：覆盖误认预览、隐藏、最小化、屏幕外、关闭场景和多次重开请求。
    private func runChecks() async throws {
        try await waitFor("冷启动主窗口应展示") { WindowManager.mainWindow()?.isVisible == true }
        try require(NSApp.windows.filter { $0.isVisible && $0.title == "主窗口启动检查" }.count == 1, "冷启动应只有一个主窗口")
        try require(!NSApp.windows.contains { $0.isVisible && $0.title == WindowManager.diagnosticsTitle }, "启动不应显示诊断窗口")
        try checkDelegateForwarding()
        let preview = NSWindow(contentRect: CGRect(x: 120, y: 120, width: 300, height: 220), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        preview.identifier = NSUserInterfaceItemIdentifier("bingPreview")
        preview.title = "云屿壁纸" // 故意与正式主窗口同名，验证不按标题识别
        preview.isReleasedWhenClosed = false
        preview.makeKeyAndOrderFront(nil)
        defer { preview.close() }
        guard let first = WindowManager.mainWindow() else { throw failure("主窗口未注册") }
        try require(first !== preview, "预览窗口不能被识别成主窗口")

        first.orderOut(nil)
        WindowManager.showMainWindow()
        try await waitFor("隐藏的主窗口应恢复") { first.isVisible }
        first.miniaturize(nil)
        try await Task.sleep(for: .milliseconds(500))
        WindowManager.showMainWindow()
        try await waitFor("最小化的主窗口应恢复") { first.isVisible && !first.isMiniaturized }
        first.setFrameOrigin(CGPoint(x: 50_000, y: 50_000))
        WindowManager.showMainWindow()
        try require(NSScreen.screens.contains { $0.visibleFrame.intersects(first.frame) }, "屏幕外主窗口应回到可见屏幕")

        for round in 1...3 {
            guard let current = WindowManager.mainWindow() else { throw failure("第 \(round) 轮缺少主窗口") }
            current.performClose(nil)
            try await waitFor("关闭时应清理主窗口注册") { WindowManager.mainWindow() == nil }
            // 模拟 NSView 更新期间已入队的旧窗口回调，不能重新占用主场景。
            WindowManager.registerMainWindow(current)
            try require(WindowManager.mainWindow() == nil, "关闭后的迟到回调不能恢复旧窗口")
            try await Task.sleep(for: .milliseconds(150))
            for _ in 0..<3 { WindowManager.showMainWindow() }
            try await waitFor("关闭后应通过 SwiftUI 重建主窗口") { WindowManager.mainWindow()?.isVisible == true }
            try require(NSApp.windows.filter { $0.isVisible && $0.title == "主窗口启动检查" }.count == 1, "重复重开请求不能创建额外主窗口")
        }
    }

    // checkDelegateForwarding：确认关闭、移动通知和禁止关闭结果仍尊重原始代理。
    private func checkDelegateForwarding() throws {
        let window = NSWindow(contentRect: CGRect(x: 10, y: 10, width: 200, height: 150), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let original = OriginalWindowDelegate()
        window.delegate = original
        let bridge = MainWindowDelegateProxy(window: window, shouldClose: { _ in true })
        window.delegate = bridge
        let selector = #selector(NSWindowDelegate.windowDidMove(_:))
        try require(bridge.responds(to: selector), "应保留原始代理的可选方法")
        bridge.perform(selector, with: Notification(name: NSWindow.didMoveNotification, object: window))
        try require(original.moveCount == 1, "未拦截的方法应转发给原始代理")
        window.close()
        try require(original.closeCount == 1, "关闭事件应转发给原始代理")
    }

    // waitFor：有界等待原生场景异步建窗或最小化动画，不使用固定长时间阻塞。
    private func waitFor(_ message: String, condition: () -> Bool) async throws {
        for _ in 0..<60 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw failure(message)
    }

    // require：失败使用抛错，确保检查程序统一执行退出清理。
    private func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw failure(message) }
    }

    // failure：为检查失败提供可读描述。
    private func failure(_ message: String) -> NSError {
        NSError(domain: "MainWindowLaunchChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    // finish：将控制权还给之前的应用，再结束测试进程，不触及实际 wallpaper 数据。
    private func finish(code: Int32) -> Never {
        if let index = CommandLine.arguments.firstIndex(of: "--result"), CommandLine.arguments.indices.contains(index + 1) {
            try? Data(String(code).utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[index + 1]))
        }
        previousApplication?.activate(options: [])
        exit(code)
    }
}
