import AppKit

// WindowScarfFixture：专用测试应用，只操作它自己创建的窗口，验证真实辅助功能事件。
@main
struct WindowScarfFixture {
    // main：建立独立 AppKit 事件循环，测试结束后由检查进程退出。
    static func main() {
        let app = NSApplication.shared
        let delegate = FixtureDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
        _ = delegate
    }
}

// FixtureDelegate：通过仅用于检查的通知控制两个测试窗口，不接触其他应用窗口。
@MainActor
private final class FixtureDelegate: NSObject, NSApplicationDelegate {
    private var first: NSWindow!
    private var second: NSWindow!

    // applicationDidFinishLaunching：创建可访问的普通窗口并激活第一个。
    func applicationDidFinishLaunching(_ notification: Notification) {
        first = makeWindow(frame: CGRect(x: 250, y: 200, width: 700, height: 500), title: "围巾跟随检查 A")
        second = makeWindow(frame: CGRect(x: 400, y: 250, width: 650, height: 450), title: "围巾跟随检查 B")
        first.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(command(_:)), name: Notification.Name("wallpaper.scarf.fixture"), object: String(getpid()))
    }

    // makeWindow：创建测试专用标准窗口，不恢复任何用户窗口或文档。
    private func makeWindow(frame: CGRect, title: String) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        return window
    }

    // command：仅处理检查进程发给当前 PID 的移动、焦点切换和退出指令。
    @objc private func command(_ notification: Notification) {
        switch notification.userInfo?["command"] as? String {
        case "move": first.setFrameOrigin(CGPoint(x: 330, y: 220))
        case "second": second.makeKeyAndOrderFront(nil)
        case "minimize": second.miniaturize(nil)
        case "restore": second.deminiaturize(nil); second.makeKeyAndOrderFront(nil)
        case "fullscreen": second.toggleFullScreen(nil)
        case "close": second.close(); first.close()
        case "quit": NSApp.terminate(nil)
        default: break
        }
    }
}
