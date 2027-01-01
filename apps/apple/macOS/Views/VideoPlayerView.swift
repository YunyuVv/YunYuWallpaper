import AppKit
import AVFoundation
import SwiftUI

// VideoPlayerView：只在详情页预览可见时播放，节能模式下已用作壁纸的视频按需预览。
struct VideoPlayerView: View {
    let item: MediaItem
    let isMuted: Bool
    var insideScrollView = true
    var fitMode: FitMode = .fill
    @AppStorage("reduceVideoPower") private var reducePower = true
    @State private var requested = false
    @State private var inViewport = false

    var body: some View {
        let usingWallpaper = CurrentWallpaperStore.shared.playingVideoIDs.contains(item.id)
        ZStack {
            if reducePower && usingWallpaper && !requested {
                MediaThumbnailView(item: item)
                Button("播放预览", systemImage: "play.circle.fill") { requested = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.largeTitle)
                    .foregroundStyle(.white)
                    .background(.black.opacity(0.4), in: Circle())
            } else {
                VideoPreviewBridge(item: item, isMuted: isMuted, fitMode: fitMode, inViewport: !insideScrollView || inViewport)
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { inViewport = $0 }
        .onChange(of: usingWallpaper) { requested = false }
    }
}

// VideoPreviewBridge：将 SwiftUI 可见性和拆卸事件传给当前素材独占的预览视图。
private struct VideoPreviewBridge: NSViewRepresentable {
    let item: MediaItem
    let isMuted: Bool
    let fitMode: FitMode
    let inViewport: Bool

    // makeNSView：父视图按素材 ID 隔离实例，不为访问失败的素材创建占位播放器。
    func makeNSView(context: Context) -> VideoPreviewSurface {
        let view = VideoPreviewSurface()
        view.configure(item: item, muted: isMuted)
        return view
    }

    // updateNSView：滚出详情页可视区域时立即暂停。
    func updateNSView(_ view: VideoPreviewSurface, context: Context) {
        view.update(inViewport: inViewport, muted: isMuted, fit: fitMode)
    }

    // dismantleNSView：切换素材或关闭详情时同步解除播放器和文件访问。
    static func dismantleNSView(_ view: VideoPreviewSurface, coordinator: ()) {
        view.stop()
    }
}

// VideoPreviewSurface：预览窗口独立管理遮挡状态，避免最小化或隐藏后仍继续播放。
private final class VideoPreviewSurface: NSView {
    private let videoLayer = AVPlayerLayer()
    private var token: MediaAccessService.AccessToken?
    private var observer: NSObjectProtocol?
    private var inViewport = false
    private var playing = false

    // configure：播放前先设置静音，预览不阻止系统显示器休眠。
    func configure(item: MediaItem, muted: Bool) {
        do {
            let access = try MediaAccessService.beginAccess(for: item)
            token = access
            let player = AVPlayer(url: access.url)
            player.isMuted = muted
            player.preventsDisplaySleepDuringVideoPlayback = false
            videoLayer.player = player
            videoLayer.videoGravity = .resizeAspectFill
            layer = videoLayer
            wantsLayer = true
        } catch {
            LogCenter.log("[视频预览] 打开失败：\(error.localizedDescription)", level: .warning)
        }
    }

    // viewDidMoveToWindow：窗口变化时替换监听，未挂载的预览不播放。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObserver()
        if let window, videoLayer.player != nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                               object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    // update：只在可见性或静音设置变化时更新播放状态。
    func update(inViewport: Bool, muted: Bool, fit: FitMode) {
        // 与 VideoWallpaperSession 的桌面播放布局一致，切换模式时复用当前播放器。
        videoLayer.videoGravity = switch fit {
        case .fill, .tile: .resizeAspectFill
        case .fit, .center: .resizeAspect
        case .stretch: .resize
        }
        if videoLayer.player?.isMuted != muted { videoLayer.player?.isMuted = muted }
        self.inViewport = inViewport
        refresh()
    }

    // refresh：预览保留原有单次播放行为，其他界面更新不触发重播。
    private func refresh() {
        let visible = inViewport && window?.occlusionState.contains(.visible) == true
        guard visible != playing else { return }
        playing = visible
        if visible { videoLayer.player?.play() } else { videoLayer.player?.pause() }
    }

    // removeObserver：解除当前宿主窗口的监听。
    private func removeObserver() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    // stop：先释放媒体，再结束安全访问，允许重复拆卸。
    func stop() {
        removeObserver()
        videoLayer.player?.pause()
        videoLayer.player?.replaceCurrentItem(with: nil)
        videoLayer.player = nil
        token?.stopAccess()
        token = nil
    }
}
