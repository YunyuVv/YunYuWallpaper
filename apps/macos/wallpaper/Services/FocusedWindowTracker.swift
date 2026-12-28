import AppKit // 前台应用切换
import ApplicationServices // 辅助功能窗口信息和事件
import CoreGraphics // 拖动时读取已确认的 WindowServer 窗口编号

// FocusedWindowSnapshot：只保留装饰定位需要的信息，不读取窗口标题或内容。
struct FocusedWindowSnapshot: Equatable {
    let processID: pid_t
    let frame: CGRect // AppKit 全局坐标
}

// FocusedWindowTracking：隔离系统窗口访问，允许用事件测试替身验证围巾生命周期。
@MainActor
protocol FocusedWindowTracking: AnyObject {
    var hasPermission: Bool { get }
    var onChange: ((FocusedWindowSnapshot?) -> Void)? { get set }
    func start()
    func refresh()
    func stop()
}

// focusedWindowAXCallback：观察器只接入主运行循环，因此同步回调可安全回到主 actor。
nonisolated private func focusedWindowAXCallback(_ observer: AXObserver, _ element: AXUIElement, _ notification: CFString, _ refcon: UnsafeMutableRawPointer?) {
    guard let refcon else { return }
    let tracker = Unmanaged<FocusedWindowTracker>.fromOpaque(refcon).takeUnretainedValue()
    let name = notification as String
    let geometryOnly = [kAXMovedNotification, kAXResizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification].contains(name)
    MainActor.assumeIsolated {
        tracker.scheduleRefresh(refreshFocus: !geometryOnly)
    }
}

// FocusedWindowTracker：只监听当前应用的焦点窗口，移动事件合并更新，空闲时不轮询。
@MainActor
final class FocusedWindowTracker: FocusedWindowTracking {
    var onChange: ((FocusedWindowSnapshot?) -> Void)?
    var hasPermission: Bool { AXIsProcessTrusted() }
    private var workspaceTokens: [NSObjectProtocol] = []
    private var observer: AXObserver?
    private var application: AXUIElement?
    private var processID: pid_t?
    private var refreshWork: DispatchWorkItem?
    private var settledRefreshWork: DispatchWorkItem? // 窗口动画结束后仅补做一次最终校准
    private var needsFocusRefresh = false // 焦点变化优先于拖动期间的几何快速路径
    private var latest: FocusedWindowSnapshot?
    private var isStarted = false
    private let dragFollower = WindowDragFollower() // 事件驱动的拖动跟随，静止时不查询
    private var focusedWindow: AXUIElement?
    private var windowID: CGWindowID?

    // start：监听前台应用变化后绑定单个 AXObserver，不监听全部后台应用。
    func start() {
        guard !isStarted else { return }
        isStarted = true
        dragFollower.onGeometryChange = { [weak self] in self?.refreshTrackedGeometry() }
        dragFollower.onMouseReleased = { [weak self] in self?.scheduleRefresh() }
        dragFollower.start()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isStarted else { return }
                    self.publish(nil) // 切换过程中先隐藏，避免围巾留在旧窗口上
                    self.refresh()
                }
            })
        }
        refresh()
    }

    // refresh：读取前台普通窗口位置，权限撤回或不适合装饰时立即隐藏。
    func refresh() {
        guard isStarted else { return }
        guard hasPermission, let frontmost = NSWorkspace.shared.frontmostApplication,
              !frontmost.isHidden, frontmost.activationPolicy == .regular else {
            detachObserver()
            publish(nil)
            return
        }
        if processID != frontmost.processIdentifier {
            attachObserver(to: frontmost.processIdentifier)
        }
        guard let application else { publish(nil); return }
        guard let focused = attribute(kAXFocusedWindowAttribute, of: application),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { publish(nil); return }
        let window = unsafeDowncast(focused, to: AXUIElement.self)
        guard attribute(kAXRoleAttribute, of: window) as? String == kAXWindowRole,
              attribute(kAXSubroleAttribute, of: window) as? String == kAXStandardWindowSubrole,
              attribute(kAXMinimizedAttribute, of: window) as? Bool != true,
              attribute("AXFullScreen", of: window) as? Bool != true,
              let position = pointAttribute(kAXPositionAttribute, of: window),
              let size = sizeAttribute(kAXSizeAttribute, of: window),
              let main = NSScreen.screens.first else {
            publish(nil)
            return
        }
        let axFrame = CGRect(origin: position, size: size)
        var frame = WindowScarfLayout.appKitFrame(from: axFrame, mainScreenTop: main.frame.maxY)
        if focusedWindow == nil || !CFEqual(focusedWindow, window) || windowID == nil {
            focusedWindow = window
            windowID = WindowServerGeometry.windowID(processID: frontmost.processIdentifier, frame: frame, mainScreenTop: main.frame.maxY)
        }
        if let windowID, let actual = WindowServerGeometry.frame(windowID: windowID, processID: frontmost.processIdentifier, mainScreenTop: main.frame.maxY) {
            frame = actual // 目标应用在拖动结束前可能仍报告旧 AX 坐标
        }
        // 如果应用不报告 AXFullScreen，整屏尺寸也按全屏处理。
        let coversScreen = NSScreen.screens.contains { abs(frame.minX - $0.frame.minX) < 2 && abs(frame.minY - $0.frame.minY) < 2 && abs(frame.width - $0.frame.width) < 2 && abs(frame.height - $0.frame.height) < 2 }
        guard !coversScreen else { publish(nil); return }
        let snapshot = FocusedWindowSnapshot(processID: frontmost.processIdentifier, frame: frame)
        latest = snapshot
        onChange?(snapshot) // 显式刷新也用于唤醒后恢复，同坐标由服务层去重
    }

    // stop：取消待处理事件、解除 AX 和工作空间通知，停止后不再访问其他应用。
    func stop() {
        isStarted = false
        refreshWork?.cancel()
        refreshWork = nil
        settledRefreshWork?.cancel()
        settledRefreshWork = nil
        needsFocusRefresh = false
        dragFollower.stop()
        detachObserver()
        for token in workspaceTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        workspaceTokens.removeAll()
        publish(nil)
    }

    // refreshTrackedGeometry：拖动时只读取已匹配窗口的位置，绕过耗时且可能延迟的跨进程 AX 调用。
    private func refreshTrackedGeometry() {
        guard isStarted, let processID, let windowID, let latest,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processID,
              let main = NSScreen.screens.first else { return }
        guard let frame = WindowServerGeometry.frame(windowID: windowID, processID: processID, mainScreenTop: main.frame.maxY) else {
            publish(nil)
            return
        }
        let coversScreen = NSScreen.screens.contains { abs(frame.minX - $0.frame.minX) < 2 && abs(frame.minY - $0.frame.minY) < 2 && abs(frame.width - $0.frame.width) < 2 && abs(frame.height - $0.frame.height) < 2 }
        guard !coversScreen else { publish(nil); return }
        guard frame != latest.frame else { return }
        publish(FocusedWindowSnapshot(processID: processID, frame: frame))
    }

    // scheduleRefresh：将高频移动和缩放通知合并到最多约每 33 毫秒一次，无周期轮询。
    fileprivate func scheduleRefresh(refreshFocus: Bool = false) {
        guard isStarted else { return }
        needsFocusRefresh = needsFocusRefresh || refreshFocus
        guard refreshWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isStarted else { return }
            self.refreshWork = nil
            let refreshFocus = self.needsFocusRefresh
            self.needsFocusRefresh = false
            if self.dragFollower.isDragging && NSEvent.pressedMouseButtons & 1 != 0 && self.windowID != nil && !refreshFocus {
                self.refreshTrackedGeometry() // 原生拖动循环期间避免 AX 消息等待导致围巾卡住
            } else {
                self.refresh()
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(33), execute: work)
        settledRefreshWork?.cancel()
        let settled = DispatchWorkItem { [weak self] in
            guard let self, self.isStarted else { return }
            self.settledRefreshWork = nil
            self.refresh() // 全屏转换的 AX 通知可能早于系统窗口动画完成
        }
        settledRefreshWork = settled
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700), execute: settled)
    }

    // attachObserver：应用级注册可接收该应用窗口事件，保留一个主运行循环事件源。
    private func attachObserver(to pid: pid_t) {
        detachObserver()
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15) // 无响应应用不应长时间阻塞界面
        var next: AXObserver?
        guard AXObserverCreate(pid, focusedWindowAXCallback, &next) == .success, let next else { return }
        let notifications = [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXWindowCreatedNotification, kAXMovedNotification, kAXResizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification, kAXUIElementDestroyedNotification]
        for name in notifications {
            _ = AXObserverAddNotification(next, app, name as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        observer = next
        application = app
        processID = pid
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(next), .commonModes)
    }

    // detachObserver：先移除事件源，再释放观察器，避免回调访问已停止的跟踪器。
    private func detachObserver() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        application = nil
        processID = nil
        focusedWindow = nil
        windowID = nil
    }

    // publish：相同窗口和坐标不重复更新装饰窗口。
    private func publish(_ snapshot: FocusedWindowSnapshot?) {
        guard latest != snapshot else { return }
        latest = snapshot
        onChange?(snapshot)
    }

    // attribute：读取单个辅助功能属性，权限或兼容性失败时返回空。
    private func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    // pointAttribute：仅将 CGPoint 类型的 AXValue 解码为位置。
    private func pointAttribute(_ name: String, of element: AXUIElement) -> CGPoint? {
        guard let value = attribute(name, of: element), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        var point = CGPoint.zero
        guard AXValueGetType(axValue) == .cgPoint, AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    // sizeAttribute：仅将 CGSize 类型的 AXValue 解码为大小。
    private func sizeAttribute(_ name: String, of element: AXUIElement) -> CGSize? {
        guard let value = attribute(name, of: element), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        var size = CGSize.zero
        guard AXValueGetType(axValue) == .cgSize, AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }
}
