import SwiftUI // 应用级窗口命令在主窗口不存在时仍可用

// MainWindowCommands：在应用菜单建立场景打开入口，避免必须先有主窗口才能获取 openWindow 的循环依赖。
struct MainWindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let action = openWindow
        let _ = WindowManager.configureSceneOpener { action(id: WindowManager.mainSceneID) }
        CommandGroup(before: .windowArrangement) {
            Button("显示主窗口") { WindowManager.showMainWindow() }
                .keyboardShortcut("0", modifiers: .command)
        }
    }
}
