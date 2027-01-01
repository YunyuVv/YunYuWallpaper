import AppKit
import AVFoundation

// VideoWallpaperSurface：隔离窗口和播放器，独立检查可注入离屏图层，不改变真实桌面。
@MainActor
protocol VideoWallpaperSurface: AnyObject {
    var videoLayer: AVPlayerLayer { get }
    var visible: Bool { get }
    var visibilityChanged: (() -> Void)? { get set }
    // resize：按全局屏幕坐标调整窗口。
    func resize(to frame: CGRect)
    // close：撤下窗口并解除监听。
    func close()
}

// DesktopVideoSurface：一个显示器对应一个桌面层窗口，不抢焦点、不接收鼠标事件。
@MainActor
final class DesktopVideoSurface: VideoWallpaperSurface {
    private let window: NSWindow
    let videoLayer = AVPlayerLayer()
    private var observer: NSObjectProtocol?
    var visibilityChanged: (() -> Void)?
    var visible: Bool { window.occlusionState.contains(.visible) }

    // init：直接使用屏幕的全局坐标，播放器图层跟随内容视图调整大小。
    init(frame: CGRect) {
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isMovable = false
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.layer = videoLayer
        view.wantsLayer = true
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        window.setFrame(frame, display: true)
        window.orderBack(nil)
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                           object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.visibilityChanged?() }
        }
    }

    // resize：保留播放器和进度，仅在屏幕布局变化时调整窗口。
    func resize(to frame: CGRect) {
        if window.frame != frame { window.setFrame(frame, display: true) }
    }

    // close：注销遮挡通知后再关闭窗口，避免回调重新激活播放。
    func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        window.close()
    }
}

// VideoWallpaperSession：单屏播放、循环和资源回收的所有者，只根据当前策略改变播放状态。
@MainActor
final class VideoWallpaperSession {
    private let surface: any VideoWallpaperSurface
    private let url: URL
    private let player = AVPlayer()
    private let idleDelay: Duration
    private var releaseTask: Task<Void, Never>?
    private var endObserver: NSObjectProtocol?
    private var resumeTime = CMTime.zero
    private var decision: VideoPlaybackPolicy.Decision?
    private var stopped = false
    var wantsPlayback: Bool { decision?.play == true }

    // init：本地文件交给原生播放器直接显示，静音并允许系统按正常策略熄屏。
    init(url: URL, surface: any VideoWallpaperSurface, idleDelay: Duration = .seconds(15),
         visibilityChanged: @escaping () -> Void) {
        self.url = url
        self.surface = surface
        self.idleDelay = idleDelay
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        surface.videoLayer.player = player
        surface.visibilityChanged = visibilityChanged
    }

    // update：屏幕移动、缩放或适配方式变化不需要重建播放条目。
    func update(frame: CGRect, fit: FitMode) {
        surface.resize(to: frame)
        let gravity: AVLayerVideoGravity = switch fit {
        case .fill, .tile: .resizeAspectFill
        case .fit, .center: .resizeAspect
        case .stretch: .resize
        }
        if surface.videoLayer.videoGravity != gravity { surface.videoLayer.videoGravity = gravity }
    }

    // apply：只响应决策变化，不可见时延迟卸载以避免切换窗口造成频繁重建。
    func apply(_ policy: VideoPlaybackPolicy) {
        let next = policy.decision(visible: surface.visible)
        guard !stopped, decision != next else { return }
        decision = next
        releaseTask?.cancel()
        releaseTask = nil
        if !next.play { player.pause() }
        if next.unloadWhenIdle {
            guard player.currentItem != nil else { return }
            releaseTask = Task { [weak self, idleDelay] in
                do { try await Task.sleep(for: idleDelay) } catch { return }
                guard let self, !Task.isCancelled, decision?.unloadWhenIdle == true else { return }
                let time = player.currentTime()
                resumeTime = time.isNumeric ? time : .zero
                unload()
                releaseTask = nil
            }
            return
        }
        if player.currentItem == nil { load() }
        if next.play { player.play() }
    }

    // load：仅为需要显示的屏幕建立原生播放条目，结束通知只对应本次条目。
    private func load() {
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        // 默认容差会回退到更早的关键帧，短片在节能恢复后容易从头开始。
        if resumeTime > .zero { player.seek(to: resumeTime, toleranceBefore: .zero, toleranceAfter: .zero) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                             object: item, queue: .main) { [weak self, weak item] _ in
            MainActor.assumeIsolated {
                guard let self, let item, self.player.currentItem === item, !self.stopped else { return }
                self.player.seek(to: .zero)
                if self.wantsPlayback { self.player.play() }
            }
        }
    }

    // unload：解除当前播放条目和循环通知，保留窗口以便继续接收可见性事件。
    private func unload() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
    }

    // stop：彻底停止后即使通知或延迟任务到达也不会重开播放器。
    func stop() {
        guard !stopped else { return }
        stopped = true
        decision = nil
        releaseTask?.cancel()
        releaseTask = nil
        surface.visibilityChanged = nil
        player.pause()
        surface.videoLayer.player = nil
        unload()
        surface.close()
    }
}
