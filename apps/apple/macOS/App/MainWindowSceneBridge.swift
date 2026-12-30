import AppKit // 获取主场景对应的原生窗口
import SwiftUI // 原生场景打开动作

// MainWindowSceneBridge：连接主场景与 WindowManager，不在页面上添加任何可见内容。
struct MainWindowSceneBridge: NSViewRepresentable {
    let onWindowReady: (NSWindow) -> Void

    // makeNSView：将主场景原生窗口就绪回调接入窗口读取视图。
    func makeNSView(context: Context) -> MainWindowReaderView {
        let view = MainWindowReaderView()
        view.onWindowReady = onWindowReady
        return view
    }

    // updateNSView：刷新窗口就绪回调，注册过程本身保证幂等。
    func updateNSView(_ nsView: MainWindowReaderView, context: Context) {
        nsView.onWindowReady = onWindowReady
        nsView.registerIfReady()
    }
}

// MainWindowReaderView：在 SwiftUI 视图关联 NSWindow 后注册，消除启动通知与建窗之间的先后依赖。
@MainActor
final class MainWindowReaderView: NSView {
    var onWindowReady: ((NSWindow) -> Void)?

    // viewDidMoveToWindow：等待当前布局阶段结束后处理窗口，避免注册时修改 SwiftUI 更新中的状态。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowBecameKey(_:)), name: NSWindow.didBecomeKeyNotification, object: window)
        }
        registerIfReady()
    }

    // windowBecameKey：SwiftUI 可能复用关闭前的 NSWindow 和视图，恢复焦点时补做注册。
    @objc private func windowBecameKey(_ notification: Notification) {
        registerIfReady()
    }

    // registerIfReady：场景重新显示或首次建窗时，在当前更新周期后注册实际窗口。
    func registerIfReady() {
        guard let window else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window else { return }
            self.onWindowReady?(window)
        }
    }
}
