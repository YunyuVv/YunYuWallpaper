import AppKit
import SwiftUI

/// 侧栏拥有键盘焦点时也能搜索。只使用主窗口当前工具栏，避免在设置或预览中误操作后台页面。
struct WallpaperCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("搜索壁纸") {
                guard let window = WindowManager.mainWindow(), window.isKeyWindow else { return }
                let search = window.toolbar?.items.compactMap { $0 as? NSSearchToolbarItem }.first
                search?.beginSearchInteraction()
            }
            .keyboardShortcut("f", modifiers: .command)
        }
    }
}
