import AppKit
import SwiftUI

extension FocusedValues {
    /// 只有当前页面能响应展开命令，避免切换页面后操作上一个搜索框。
    @Entry var wallpaperSearch: Binding<Bool>?
}

extension View {
    /// 发现、云屿图库和我的壁纸共用原生搜索框，收起时只占一个放大镜的位置。
    func wallpaperSearch(text: Binding<String>, prompt: String) -> some View {
        modifier(WallpaperSearchField(text: text, prompt: prompt))
    }
}

/// 在工具栏按需挂载搜索。保留有内容的输入框，避免筛选条件在失焦时消失。
private struct WallpaperSearchField: ViewModifier {
    @Binding var text: String
    let prompt: String
    @State private var presented = false
    @FocusState private var focused: Bool

    /// 原生搜索负责处理 Esc 和取消按钮，清空并失焦后恢复放大镜。
    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.wallpaperSearch, $presented)
            .background {
                if presented || !text.isEmpty {
                    Color.clear
                        .searchable(text: $text, placement: .toolbar, prompt: Text(prompt))
                        .searchFocused($focused)
                        .onAppear { focused = true }
                        .onChange(of: focused || !text.isEmpty) {
                            if !focused && text.isEmpty { presented = false }
                        }
                }
            }
            .toolbar {
                if !presented && text.isEmpty {
                    Button(prompt, systemImage: "magnifyingglass") { presented = true }
                        .help("\(prompt) (⌘F)")
                }
            }
    }
}

/// 只操作当前主窗口的搜索，避免设置或预览窗口把键盘焦点交给后台界面。
struct WallpaperCommands: Commands {
    @FocusedBinding(\.wallpaperSearch) private var wallpaperSearch

    var body: some Commands {
        CommandGroup(after: .textEditing) {
            Button("搜索壁纸") {
                guard let window = WindowManager.mainWindow(), window.isKeyWindow, window.attachedSheet == nil else { return }
                if let search = window.toolbar?.items.compactMap({ $0 as? NSSearchToolbarItem }).first {
                    search.beginSearchInteraction()
                } else if wallpaperSearch != nil {
                    wallpaperSearch = true
                }
            }
            .keyboardShortcut("f", modifiers: .command)
        }
    }
}
