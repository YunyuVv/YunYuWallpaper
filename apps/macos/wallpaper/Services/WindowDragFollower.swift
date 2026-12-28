import AppKit // 仅监听鼠标拖动，不拦截或修改事件
import CoreGraphics // WindowServer 窗口几何信息

// WindowServerGeometry：只读取窗口编号和位置，不截屏，也不读取窗口标题或内容。
enum WindowServerGeometry {
    // windowID：在焦点变化时按所属进程和原始坐标匹配目标窗口，避免误跟随同应用的其他窗口。
    static func windowID(processID: pid_t, frame: CGRect, mainScreenTop: CGFloat) -> CGWindowID? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? pid_t == processID,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            let candidate = WindowScarfLayout.appKitFrame(from: rect, mainScreenTop: mainScreenTop)
            if abs(candidate.minX - frame.minX) < 3, abs(candidate.minY - frame.minY) < 3,
               abs(candidate.width - frame.width) < 3, abs(candidate.height - frame.height) < 3 {
                return window[kCGWindowNumber as String] as? CGWindowID
            }
        }
        return nil
    }

    // frame：按已确认的窗口编号读取实际位置，拖动中不依赖目标应用响应 AX 请求。
    static func frame(windowID: CGWindowID, processID: pid_t, mainScreenTop: CGFloat) -> CGRect? {
        guard let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]],
              let window = windows.first,
              window[kCGWindowNumber as String] as? CGWindowID == windowID,
              window[kCGWindowOwnerPID as String] as? pid_t == processID,
              window[kCGWindowIsOnscreen as String] as? Bool == true,
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        return WindowScarfLayout.appKitFrame(from: rect, mainScreenTop: mainScreenTop)
    }
}

// WindowDragFollower：拖动事件触发时才刷新几何，最多每秒 60 次；空闲时没有 Timer 或查询。
@MainActor
final class WindowDragFollower {
    private(set) var isDragging = false
    var onGeometryChange: (() -> Void)?
    var onMouseReleased: (() -> Void)?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var moveTokens: [NSObjectProtocol] = []
    private var lastSampleTime = -Double.infinity
    private var isStarted = false

    // start：外部应用通过全局鼠标事件跟随，本应用通过原生窗口移动通知补齐嵌套拖动循环。
    func start() {
        guard !isStarted else { return }
        isStarted = true
        let mask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let isReleased = event.type == .leftMouseUp
            let timestamp = event.timestamp
            MainActor.assumeIsolated { self?.sample(at: timestamp, isReleased: isReleased) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.sample(at: event.timestamp, isReleased: event.type == .leftMouseUp)
            return event // 原样返回，绝不阻止原窗口收到鼠标事件
        }
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            moveTokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                guard let window = notification.object as? NSWindow, !(window is SeasonalAtmosphereWindow) else { return }
                MainActor.assumeIsolated {
                    self?.sample(at: ProcessInfo.processInfo.systemUptime, isReleased: false, isMouseDrag: false)
                }
            })
        }
    }

    // sample：按真实事件时间限频；鼠标松开始终校准最后一个位置，避免丢失拖动尾帧。
    func sample(at timestamp: TimeInterval, isReleased: Bool, isMouseDrag: Bool = true) {
        guard isStarted else { return }
        if isReleased { isDragging = false }
        else if isMouseDrag { isDragging = true } // 程序移动或全屏动画的窗口通知不代表鼠标正在拖动
        guard isReleased || timestamp - lastSampleTime >= 1.0 / 60 else { return }
        lastSampleTime = timestamp
        onGeometryChange?()
        if isReleased {
            lastSampleTime = -Double.infinity
            onMouseReleased?()
        }
    }

    // stop：总开关关闭后移除事件监听，不留下鼠标采样或窗口通知回调。
    func stop() {
        isStarted = false
        isDragging = false
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        for token in moveTokens { NotificationCenter.default.removeObserver(token) }
        moveTokens.removeAll()
        lastSampleTime = -Double.infinity
    }
}
