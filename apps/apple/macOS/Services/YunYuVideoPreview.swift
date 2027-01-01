import AVFoundation
import Foundation
import Observation

extension YunYuDetail {
    /// 只给已选中的动态版本提供预览。优先使用体积最小的预览片，老作品可按需播放所选原视频。
    func videoSource(for asset: YunYuAsset, original: Bool = false) -> YunYuAsset? {
        guard asset.isVideo, asset.fileExtension != nil, asset.sizeBytes > 0,
              let version = versions.first(where: {
                  $0.id == asset.id && $0.sha256 == asset.sha256 &&
                  $0.mimeType == asset.mimeType && $0.sizeBytes == asset.sizeBytes
              }) else { return nil }
        if original { return version }
        let clips = assets.filter {
            $0.role == "video_preview" && $0.sizeBytes > 0 &&
            ["video/mp4", "video/quicktime", "video/webm"].contains($0.mimeType)
        }
        return clips.min { $0.sizeBytes < $1.sizeBytes } ?? version
    }

    /// 自动预览严格限定为轻量短片。旧作品没有预览片时只能手动播放原视频。
    var hoverClip: YunYuAsset? {
        guard let video = versions.first(where: { $0.isVideo }),
              let clip = videoSource(for: video), clip.role == "video_preview",
              clip.sizeBytes <= 2 * 1024 * 1024, let duration = clip.durationMs,
              (1...6500).contains(duration), min(clip.width, clip.height) <= 720,
              max(clip.width, clip.height) <= 1280,
              !versions.contains(where: { $0.isVideo && ($0.url == clip.url || $0.sha256 == clip.sha256) })
        else { return nil }
        return clip
    }
}

/// 一个详情页至多持有一个静音播放器。只有明确点击才解析流地址，不写入下载目录或偏好。
@MainActor
@Observable
final class YunYuVideoPreview {
    /// 预览的加载与失败独立于保存任务，网络异常不阻止用户下载成品。
    enum Phase { case idle, loading, playing, paused, ended, failed }

    private(set) var phase = Phase.idle
    private(set) var player: AVPlayer?
    private(set) var started = false
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    var repeats = false
    @ObservationIgnored private var clock: Any?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var initialBuffer: NSKeyValueObservation?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var notifications: [NSObjectProtocol] = []

    /// 本地文件来自导入服务的完整性检查。联网重试时刷新临时地址，作品发生替换则放弃。
    func play(detail: YunYuDetail, asset: YunYuAsset, localFile: URL?, service: YunYuCatalogService, original: Bool = false) {
        guard asset.isVideo, player == nil, phase != .loading else { return }
        let refresh = phase == .failed
        phase = .loading
        let token = generation
        preparation = Task { [weak self] in
            do {
                let url: URL
                if let localFile, localFile.isFileURL {
                    url = localFile
                } else {
                    let current = refresh ? try await service.detail(id: detail.id) : detail
                    guard let source = current.videoSource(for: asset, original: original) else { throw YunYuError.withdrawn }
                    try await service.validateURL(source.url)
                    url = source.url
                }
                try Task.checkCancellation()
                self?.start(url, token: token, trackTime: true)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish(.failed, token: token)
            }
        }
    }

    /// 悬停入口只接受协调器已检查的本地路径或专属预览地址，不执行原片回退。
    fileprivate func playHover(_ url: URL) {
        stop()
        phase = .loading
        start(url, token: generation, trackTime: false)
    }

    /// 先静音再启动。限制预缓冲，避免暂停时继续拉取内容，也不阻止显示器休眠。
    private func start(_ url: URL, token: UUID, trackTime: Bool) {
        guard token == generation else { return }
        preparation = nil
        let source = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [HTTPCookie]()])
        let item = AVPlayerItem(asset: source)
        item.preferredForwardBufferDuration = 1.5
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = false
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .pause
        self.player = player
        if trackTime {
            // 仅详情页需要进度，卡片悬停不产生周期性的视图刷新。
            clock = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
                MainActor.assumeIsolated {
                    guard let self, self.generation == token, time.isNumeric else { return }
                    self.updateDuration()
                    self.elapsed = max(0, time.seconds)
                }
            }
        }
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                let status = item.status
                Task { @MainActor in
                    if status == .failed { self?.finish(.failed, token: token) }
                    if status == .readyToPlay { self?.startBufferedVideo(token: token) }
                }
            },
            player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.updateStatus(token: token) }
            }
        ]
        let center = NotificationCenter.default
        notifications = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reachedEnd(token: token) }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(.failed, token: token) }
            }
        ]
        if !url.isFileURL {
            // 旧作品可能只有高码率原片。首帧已有少量缓冲时尝试起播，卡顿恢复交还系统。
            initialBuffer = item.observe(\.loadedTimeRanges, options: [.initial, .new]) { [weak self] item, _ in
                guard let range = item.loadedTimeRanges.first?.timeRangeValue,
                      range.start.seconds <= 0.1, range.duration.seconds >= 0.3 else { return }
                Task { @MainActor in self?.startBufferedVideo(token: token) }
            }
        }
        player.play()
    }

    /// 只干预首次等待。开始播放后，后续卡顿由系统根据网速决定何时继续。
    private func startBufferedVideo(token: UUID) {
        guard token == generation, initialBuffer != nil, let player,
              player.currentItem?.status == .readyToPlay, player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
              let range = player.currentItem?.loadedTimeRanges.first?.timeRangeValue,
              range.start.seconds <= 0.1, range.duration.seconds >= 0.3 else { return }
        initialBuffer = nil
        player.playImmediately(atRate: 1)
    }

    /// 首帧和缓冲恢复跟随播放器实际状态，旧播放器的异步通知不进入下一次预览。
    private func updateStatus(token: UUID) {
        guard token == generation, let player, phase != .paused else { return }
        switch player.timeControlStatus {
        case .playing:
            initialBuffer = nil
            if clock != nil { updateDuration() }
            started = true
            phase = .playing
        case .waitingToPlayAtSpecifiedRate: phase = .loading
        default: break
        }
    }

    /// 进度条遵循实际播放文件的时长，短预览片和原片的时间轴不能混用。
    private func updateDuration() {
        guard let time = player?.currentItem?.duration, time.isNumeric, time.seconds > 0 else { return }
        if duration != time.seconds { duration = time.seconds }
    }

    /// 松开进度条才发起一次定位，保留暂停状态，防止慢网拖动时不断请求远端分片。
    func seek(to seconds: Double) {
        guard let player, duration > 0, seconds.isFinite, phase == .playing || phase == .paused else { return }
        elapsed = min(max(0, seconds), max(0, duration - 0.05))
        player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// 循环仅由详情页显式开启，片尾复用现有播放器，手动停止时不会重新拉取视频。
    private func reachedEnd(token: UUID) {
        guard token == generation else { return }
        guard repeats, clock != nil, let player else { finish(.ended, token: token); return }
        elapsed = 0
        player.seek(to: .zero)
        if phase != .paused { player.play() }
    }

    /// 暂停时保留当前帧，继续沿用同一播放器和缓冲区。
    func togglePause() {
        guard let player else { return }
        if phase == .playing {
            phase = .paused
            player.pause()
        } else if phase == .paused {
            phase = .loading
            player.playImmediately(atRate: 1)
        }
    }

    /// 主动停止、下载、切图和关闭窗口都立即撤销后续播放意图。
    func stop() {
        finish(.idle, token: generation)
    }

    /// 先使观察回调失效，再移除播放项并取消资源加载，播完保留重播入口。
    private func finish(_ result: Phase, token: UUID) {
        guard token == generation else { return }
        generation = UUID()
        preparation?.cancel()
        preparation = nil
        initialBuffer = nil
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        notifications.removeAll()
        if let clock { player?.removeTimeObserver(clock) }
        clock = nil
        elapsed = 0
        duration = 0
        repeats = false
        player?.pause()
        player?.currentItem?.asset.cancelLoading()
        player?.replaceCurrentItem(with: nil)
        player = nil
        started = false
        phase = result
        if result == .failed { LogCenter.log("[云屿图库] 视频预览失败", level: .warning) }
    }

    /// 弹窗被宿主直接销毁时也清理通知和网络资源。
    isolated deinit {
        stop()
    }
}

/// 单窗口只允许一个悬停任务占用播放器。切卡先失效旧令牌，避免迟到的详情请求抢占新卡片。
@Observable final class HoverPlayback {
    let preview = YunYuVideoPreview()
    private(set) var owner: UUID?
    @ObservationIgnored private var access: MediaAccessService.AccessToken?

    /// 先等待稳定悬停，再访问书签或请求详情。没有合格预览片时静默保留封面。
    func run(_ token: UUID, item: MediaItem?, work: YunYuWork?, service: YunYuCatalogService?) async {
        guard !Task.isCancelled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        stop()
        owner = token
        defer { stop(token) }
        do {
            try await Task.sleep(for: .milliseconds(600))
            guard owner == token, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            if let item, item.type == .video {
                let resolved = try MediaAccessService.beginAccess(for: item)
                access = resolved
                guard resolved.url.isFileURL else { return }
                preview.playHover(resolved.url)
            } else if let work, work.hasVideo, let service {
                let detail = try await service.detail(for: work)
                guard detail.id == work.id, let clip = detail.hoverClip, owner == token else { return }
                try await service.validateURL(clip.url)
                guard !Task.isCancelled, owner == token, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                preview.playHover(clip.url)
            } else { return }
            try await Task.sleep(for: .seconds(7))
        } catch { return }
    }

    /// 释放对应卡片持有的资源；打开详情、切页、失焦可无条件停止。
    func stop(_ token: UUID? = nil) {
        guard token == nil || token == owner else { return }
        owner = nil
        preview.stop()
        access?.stopAccess()
        access = nil
    }
}
