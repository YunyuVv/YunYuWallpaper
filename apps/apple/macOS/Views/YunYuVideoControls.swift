import AppKit
import AVFoundation
import SwiftUI

/// 在标题旁控制播放，避免在画面中央遮挡壁纸主体。缓冲时同一位置可以取消。
struct YunYuVideoControls: View {
    let preview: YunYuVideoPreview
    let play: () -> Void

    private var action: (name: String, symbol: String) {
        switch preview.phase {
        case .idle: ("播放预览", "play.fill")
        case .loading: ("取消加载", "xmark")
        case .playing: ("暂停预览", "pause.fill")
        case .paused: ("继续播放", "play.fill")
        case .ended: ("重新播放", "arrow.counterclockwise")
        case .failed: ("重试预览", "arrow.clockwise")
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: perform) {
                Image(systemName: action.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .foregroundStyle(.black)
                    .background(.white.opacity(0.95), in: .circle)
                    .overlay {
                        if preview.phase == .loading {
                            ProgressView().controlSize(.large).environment(\.colorScheme, .light)
                                .allowsHitTesting(false)
                        }
                    }
                    .contentShape(.circle)
            }
            .buttonStyle(.plain).help(action.name).accessibilityLabel(action.name)
            if preview.phase == .playing || preview.phase == .paused {
                Button("停止预览", systemImage: "stop.fill", action: preview.stop)
                    .labelStyle(.iconOnly).buttonStyle(.plain).help("停止预览")
                    .frame(width: 24, height: 32)
            }
        }
    }

    /// 在同一按钮上处理开始、取消和暂停，暂停后不会新建网络会话。
    private func perform() {
        switch preview.phase {
        case .idle, .ended, .failed: play()
        case .loading: preview.stop()
        case .playing, .paused: preview.togglePause()
        }
    }
}

/// 单独订阅播放进度，避免刷新整张壁纸、详情面板或其他卡片。
struct YunYuVideoTimeline: View {
    let preview: YunYuVideoPreview
    @State private var scrub: Double?

    var body: some View {
        let position = min(scrub ?? preview.elapsed, preview.duration)
        HStack(spacing: 10) {
            Text(time(position))
            Slider(value: Binding(get: { position }, set: { scrub = $0 }), in: 0...max(0.01, preview.duration)) { editing in
                guard !editing, let scrub else { return }
                preview.seek(to: scrub)
                self.scrub = nil
            }
            .accessibilityLabel("预览进度")
            .accessibilityValue(time(position) + " / " + time(preview.duration))
            Text(time(preview.duration))
            Button {
                preview.repeats.toggle()
            } label: {
                Image(systemName: preview.repeats ? "repeat.1" : "repeat")
                    .frame(width: 28, height: 24)
                    .background(.white.opacity(preview.repeats ? 0.24 : 0), in: .capsule)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(preview.repeats ? "关闭循环" : "循环播放")
            .accessibilityLabel("循环播放")
            .accessibilityValue(preview.repeats ? "开" : "关")
        }
        .font(.caption.monospacedDigit())
        .frame(maxWidth: 480)
    }

    /// 短片使用分秒，长视频额外显示小时。
    private func time(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// 仅承载当前播放器。切换原始构图和桌面模拟时复用播放进度。
struct YunYuVideoLayer: NSViewRepresentable {
    let preview: YunYuVideoPreview
    let fit: FitMode

    /// 窗口完全遮挡或最小化即停止联网，窗口重新出现后由用户手动恢复。
    final class Surface: NSView {
        let video = AVPlayerLayer()
        weak var preview: YunYuVideoPreview?

        /// 只观察当前承载预览的窗口，不响应其他窗口的移动。
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
            if let window {
                NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged),
                    name: NSWindow.didChangeOcclusionStateNotification, object: window)
            }
        }

        /// 避免后台解码，已被替换的图层不能停止新一轮播放。
        @objc private func visibilityChanged() {
            if let window, !window.occlusionState.contains(.visible), let player = video.player,
               player === preview?.player { preview?.stop() }
        }
    }

    /// 直接使用 AVPlayerLayer 输出帧，避免把视频帧逐张传回 SwiftUI。
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.layer = view.video
        view.wantsLayer = true
        view.video.backgroundColor = NSColor.black.cgColor
        view.preview = preview
        return view
    }

    /// 使用和实际视频桌面相同的适配规则。
    func updateNSView(_ view: Surface, context: Context) {
        if view.video.player !== preview.player { view.video.player = preview.player }
        view.video.videoGravity = switch fit {
        case .fill, .tile: .resizeAspectFill
        case .fit, .center: .resizeAspect
        case .stretch: .resize
        }
    }

    /// 解绑图层及观察者，播放器由当前作品的详情页统一释放。
    static func dismantleNSView(_ view: Surface, coordinator: ()) {
        NotificationCenter.default.removeObserver(view, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        view.video.player = nil
        view.preview = nil
    }
}

extension EnvironmentValues {
    /// 协调器由主窗口持有，预览窗口和独立快照默认不主动播放。
    @Entry var hoverPlayback: HoverPlayback?
}

/// 仅在指针所在的视频卡片挂载，静态卡片无需观察播放器和电源事件。
struct WallpaperHoverVideo: View {
    var item: MediaItem?
    var work: YunYuWork?
    var service: YunYuCatalogService?
    @State private var token = UUID()
    @Environment(\.hoverPlayback) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.isEnabled) private var enabled
    @AppStorage("reduceVideoPower") private var reducePower = true

    var body: some View {
        let onDesktop = item.map { CurrentWallpaperStore.shared.playingVideoIDs.contains($0.id) } ?? false
        if let playback, enabled, phase == .active, !reduceMotion, !(reducePower && onDesktop) {
            Color.clear.overlay {
                if playback.owner == token, playback.preview.player != nil {
                    YunYuVideoLayer(preview: playback.preview, fit: .fill)
                        .opacity(playback.preview.started ? 1 : 0)
                }
            }
            .task { await playback.run(token, item: item, work: work, service: service) }
            .onDisappear { playback.stop(token) }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                if ProcessInfo.processInfo.isLowPowerModeEnabled { playback.stop(token) }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}
