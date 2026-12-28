import AppKit // 主窗口展示和窗口位置恢复

// WindowManager：统一启动、Dock 重开和菜单栏的主窗口入口，窗口不存在时交给 SwiftUI 场景重建。
@MainActor
enum WindowManager {
    static let mainSceneID = "main"
    static let diagnosticsTitle = "监控与诊断"
    private static weak var registeredWindow: NSWindow?
    private static var openMainScene: (() -> Void)?
    private static var pendingPresentation = false
    private static var isOpeningScene = false

    // configureSceneOpener：保存来自有效 SwiftUI 场景环境的打开动作，主窗口关闭后仍可使用。
    static func configureSceneOpener(_ action: @escaping () -> Void) {
        openMainScene = action
        if pendingPresentation, mainWindow() == nil, !isOpeningScene {
            DispatchQueue.main.async {
                guard pendingPresentation, mainWindow() == nil else { return }
                requestScene()
            }
        }
    }

    // registerMainWindow：只注册主场景真正关联的 NSWindow，避免将图片预览或围巾当成主窗口。
    static func registerMainWindow(_ window: NSWindow) {
        registeredWindow = window
        isOpeningScene = false
        if pendingPresentation {
            pendingPresentation = false
            present(window)
        }
    }

    // mainWindow：注册尚未回调时，仅按 SwiftUI 的主场景标识恢复已展示窗口，不修改系统标识。
    static func mainWindow() -> NSWindow? {
        registeredWindow ?? NSApp.windows.first {
            $0.identifier?.rawValue == mainSceneID && ($0.isVisible || $0.isMiniaturized)
        }
    }

    // showMainWindow：已有窗口直接恢复，否则请求单实例场景；尚未准备好时保存请求等待注册。
    @discardableResult
    static func showMainWindow() -> Bool {
        pendingPresentation = true
        if let window = mainWindow() {
            pendingPresentation = false
            present(window)
            return true
        }
        guard openMainScene != nil else {
            LogCenter.log("[窗口] 主场景尚未准备好，等待窗口注册")
            return false // 允许启动阶段的系统默认处理继续创建场景
        }
        requestScene()
        return true
    }

    // mainWindowDidClose：窗口关闭后不再复用失效实例，下次通过 SwiftUI 重新打开。
    static func mainWindowDidClose(_ window: NSWindow) {
        guard registeredWindow === window else { return }
        registeredWindow = nil
        pendingPresentation = false
        isOpeningScene = false
        LogCenter.log("[窗口] 主窗口已关闭，下次显示时重建场景")
    }

    // requestScene：合并同一轮启动或多次 Dock 点击，避免在场景创建途中重复发送打开请求。
    private static func requestScene() {
        guard !isOpeningScene, let openMainScene else { return }
        isOpeningScene = true
        LogCenter.log("[窗口] 请求打开主场景")
        openMainScene()
    }

    // present：先取消应用隐藏和窗口最小化，再置前；显示器移除后恢复屏幕外的窗口位置。
    private static func present(_ window: NSWindow) {
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !window.styleMask.contains(.fullScreen),
           !NSScreen.screens.contains(where: { screen in
               let visible = screen.visibleFrame.intersection(window.frame)
               return !visible.isNull && visible.width >= 100 && visible.height >= 80
           }), let screen = NSScreen.main ?? NSScreen.screens.first {
            let available = screen.visibleFrame
            let size = CGSize(width: min(window.frame.width, available.width), height: min(window.frame.height, available.height))
            window.setFrame(CGRect(x: available.midX - size.width / 2, y: available.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        LogCenter.log("[窗口] 已显示主窗口")
    }
}
