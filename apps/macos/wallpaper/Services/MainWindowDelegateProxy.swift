import AppKit // 保留 SwiftUI 原有的 NSWindowDelegate 行为

// MainWindowDelegateProxy：只拦截主窗口关闭选择，其余代理消息继续转发给 SwiftUI 的原始代理。
nonisolated final class MainWindowDelegateProxy: NSObject, NSWindowDelegate {
    weak var window: NSWindow?
    private let originalDelegate: (any NSWindowDelegate)?
    private let shouldClose: @MainActor (NSWindow) -> Bool

    // init：保留原始代理，避免直接替换代理后破坏 SwiftUI 的场景关闭和重建处理。
    @MainActor
    init(window: NSWindow, shouldClose: @escaping @MainActor (NSWindow) -> Bool) {
        self.window = window
        originalDelegate = window.delegate
        self.shouldClose = shouldClose
        super.init()
    }

    // windowShouldClose：先处理本应用的关闭选择，再由原代理决定是否允许关闭。
    @MainActor
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard shouldClose(sender) else { return false }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }

    // windowWillClose：清理主窗口注册，并通知 SwiftUI 完成原有的场景关闭流程。
    @MainActor
    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow { WindowManager.mainWindowDidClose(window) }
        originalDelegate?.windowWillClose?(notification)
    }

    // responds：保留原始代理的可选协议方法，避免 AppKit 因检查不到方法而跳过系统行为。
    override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || (originalDelegate?.responds(to: selector) ?? false)
    }

    // forwardingTarget：未拦截的代理消息直接交回原始代理。
    override func forwardingTarget(for selector: Selector!) -> Any? {
        if originalDelegate?.responds(to: selector) == true { return originalDelegate }
        return super.forwardingTarget(for: selector)
    }
}
