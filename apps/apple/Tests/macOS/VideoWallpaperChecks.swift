import AppKit
import AVFoundation
import SwiftUI

// LogCenter：测试日志只输出到终端，不创建应用日志文件。
enum LogCenter {
    // Level：仅保留本检查路径使用的日志级别。
    enum Level { case info, warning, error }
    // log：避免写入正式应用目录。
    static func log(_ message: String, level: Level = .info) { print(message) }
}

// DesktopAtmosphereService：记录桌面模式切换，不触碰系统壁纸。
final class DesktopAtmosphereService {
    static let shared = DesktopAtmosphereService()
    var changes: [Bool] = []
    // setVideoActive：用于检查视频之间切换时不会短暂启动底层图片合成。
    func setVideoActive(_ active: Bool) { changes.append(active) }
}

// TestSurface：使用真实 AVPlayerLayer，模拟独立屏幕遮挡和布局变化。
final class TestSurface: VideoWallpaperSurface {
    let videoLayer = AVPlayerLayer()
    var visible = true { didSet { visibilityChanged?() } }
    var visibilityChanged: (() -> Void)?
    var frame: CGRect = .zero
    var closed = false
    // resize：记录当前模拟屏幕的位置。
    func resize(to frame: CGRect) { self.frame = frame }
    // close：检查窗口撤下之前已经释放播放器。
    func close() {
        precondition(videoLayer.player == nil && visibilityChanged == nil)
        closed = true
    }
}

// TestEnvironment：集中保存模拟屏幕和低电状态，测试时不需要更改系统设置。
final class TestEnvironment {
    let first = CGRect(x: 0, y: 0, width: 640, height: 360)
    let second = CGRect(x: 640, y: 0, width: 640, height: 360)
    var frames: [String: CGRect] = [:]
    var surfaces: [TestSurface] = []
    var lowPower = false

    // changeDisplays：在独立进程中发送与实际屏幕变化相同的进程内通知。
    func changeDisplays(_ next: [String: CGRect]) {
        frames = next
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
}

// VideoWallpaperChecks：通过真实服务和播放器验证多屏、暂停、循环和停止后的边界。
@main
struct VideoWallpaperChecks {
    // main：只用临时偏好域和独立素材，不连接 SwiftData 正式存储。
    static func main() async throws {
        let domain = "wallpaper.video.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        let item = MediaItem(type: .video, fileURL: url)
        let env = TestEnvironment()
        env.frames = ["a": env.first, "b": env.second]
        let service = VideoWallpaperService(defaults: defaults, displays: { env.frames }, makeSurface: { _ in
            let surface = TestSurface()
            env.surfaces.append(surface)
            return surface
        }, lowPower: { env.lowPower })
        try service.applyVideo(item: item, fitMode: .fill, screenID: nil)
        precondition(service.playingItemID(on: "a") == item.id && service.playingItemID(on: "b") == item.id)
        let a = env.surfaces.first { $0.frame == env.first }!
        let b = env.surfaces.first { $0.frame == env.second }!
        let player = a.videoLayer.player!
        let original = player.currentItem!
        precondition(player.isMuted && !player.preventsDisplaySleepDuringVideoPlayback && original.videoComposition == nil)
        try await waitForPlayback(player)
        try await checkLoop(player)
        b.visible = false
        precondition(b.videoLayer.player?.rate == 0 && player.rate > 0 && !service.isPaused)
        a.visible = false
        precondition(service.isPaused && player.rate == 0 && !service.isManuallyPaused)
        defaults.set(false, forKey: "pauseVideoWhenLowPower")
        await Task.yield()
        precondition(!service.isPaused && player.rate > 0, "关闭自动暂停应直接恢复")
        a.visible = true
        defaults.set(true, forKey: "pauseVideoWhenLowPower")
        env.lowPower = true
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        precondition(service.isPaused)
        service.pauseAll()
        env.lowPower = false
        NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        env.changeDisplays(["a": env.second])
        precondition(b.closed && a.frame == env.second && player.currentItem === original && service.isManuallyPaused)
        NotificationCenter.default.post(name: .AVPlayerItemDidPlayToEndTime, object: original)
        precondition(player.rate == 0, "结束回调不能绕过手动暂停")
        service.resumeAll()
        precondition(player.rate > 0)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        precondition(service.isPaused && player.rate == 0)
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        precondition(!service.isPaused)
        try service.applyVideo(item: item, fitMode: .fit, screenID: "a")
        precondition(service.playingItemID(on: "b") == nil && service.playingItemID(on: "a") == item.id)
        precondition(player.currentItem === original && a.videoLayer.videoGravity == .resizeAspect)
        do {
            try service.applyVideo(item: item, fitMode: .fill, screenID: "missing")
            fatalError("无效目标应报错")
        } catch { precondition(player.currentItem === original && service.isActive) }
        let next = MediaItem(type: .video, fileURL: url)
        try service.applyVideo(item: next, fitMode: .fill, screenID: "a")
        precondition(a.closed && player.currentItem == nil && DesktopAtmosphereService.shared.changes == [true])
        // 断开的另一块屏幕仍继承此前的全屏视频，明确切回图片后才取消它的重连。
        precondition(service.playback?.assignment(on: "b")?.itemID == item.id)
        service.stopForImage(on: "b")
        service.pauseAll()
        env.changeDisplays(["b": env.second])
        precondition(!service.isActive && env.surfaces.allSatisfy(\.closed))
        precondition(CurrentWallpaperStore.shared.currentItemID == nil)
        env.changeDisplays(["a": env.first])
        precondition(service.isActive && service.isManuallyPaused)
        precondition(CurrentWallpaperStore.shared.currentItemID == next.id)
        service.stopAll()
        let count = env.surfaces.count
        env.changeDisplays(["b": env.second, "a": env.first])
        precondition(!service.isActive && env.surfaces.count == count && CurrentWallpaperStore.shared.currentItemID == nil)
        precondition(env.surfaces.allSatisfy(\.closed))
        try service.applyVideo(item: next, fitMode: .fill, screenID: "a")
        service.stopIfUsing(item.id)
        precondition(service.isActive)
        env.changeDisplays(["b": env.second])
        service.stopIfUsing(next.id)
        env.changeDisplays(["a": env.first])
        precondition(!service.isActive && env.surfaces.count == count + 1, "删除素材后禁止旧显示器重连")
        env.changeDisplays(["a": env.first, "b": env.second])
        try service.applyVideo(item: item, fitMode: .fill, screenID: nil)
        let retained = env.surfaces.first { !$0.closed && $0.frame == env.first }!.videoLayer.player!
        precondition(service.playingItemID(on: "b") == item.id)
        let unchanged = retained.currentItem
        try service.applyVideo(item: next, fitMode: .fit, screenID: "b")
        precondition(service.playingItemID(on: "b") == next.id && retained.currentItem === unchanged)
        env.changeDisplays(["a": env.first])
        env.changeDisplays(["a": env.first, "b": env.second])
        precondition(service.playingItemID(on: "b") == next.id && retained.currentItem === unchanged)
        precondition(CurrentWallpaperStore.shared.playingVideoIDs == [item.id, next.id])
        let missing = MediaItem(type: .video, fileURL: url.appendingPathExtension("missing"))
        do {
            try service.applyVideo(item: missing, fitMode: .fit, screenID: "a")
            preconditionFailure("文件不存在时不能覆盖其他播放")
        } catch {
            precondition(retained.currentItem === unchanged && service.playingItemID(on: "b") == next.id)
        }
        service.stopIfUsing(next.id)
        precondition(service.playingItemID(on: "b") == nil && retained.currentItem === unchanged)
        try service.applyVideo(item: next, fitMode: .fill, screenID: "b")
        service.stopForImage(on: "b")
        precondition(service.playingItemID(on: "a") == item.id && service.playingItemID(on: "b") == nil)
        env.changeDisplays(["a": env.first])
        env.changeDisplays(["a": env.first, "b": env.second])
        precondition(service.playingItemID(on: "a") == item.id && service.playingItemID(on: "b") == nil)
        precondition(retained.currentItem != nil, "单屏换图不得重建另一屏的播放器")
        try service.applyVideo(item: item, fitMode: .fill, screenID: nil)
        precondition(service.playingItemID(on: "b") == item.id, "显式选择所有屏幕后应恢复视频")
        service.stopForImage(on: "b")
        service.stopForImage(on: "a")
        precondition(!service.isActive && env.surfaces.allSatisfy(\.closed))
        precondition(service.playback == nil && CurrentWallpaperStore.shared.playingVideoIDs.isEmpty)
        try await checkIdleRelease(url)
        if let index = CommandLine.arguments.firstIndex(of: "--preview") {
            try await preview(item, directory: URL(fileURLWithPath: CommandLine.arguments[index + 1]), defaults: defaults)
        }
        print("视频壁纸检查通过：播放、遮挡、设置、休眠、暂停、增量更新、重连和停止")
    }

    // checkLoop：跨过真实片尾，验证播放进度回绕后仍能前进。
    static func checkLoop(_ player: AVPlayer) async throws {
        var reachedTail = false
        for _ in 0..<160 {
            let time = player.currentTime().seconds
            if time > 1.4 { reachedTail = true }
            if reachedTail && time > 0.05 && time < 0.8 && player.rate > 0 {
                print("临时视频已自然循环")
                return
            }
            try await Task.sleep(for: .milliseconds(25))
        }
        fatalError("视频未正常循环")
    }

    // preview：在不显示窗口的情况下检查已用作壁纸的素材详情封面。
    static func preview(_ item: MediaItem, directory: URL, defaults: UserDefaults) async throws {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        CurrentWallpaperStore.shared.setCurrent(item: item)
        defer { CurrentWallpaperStore.shared.clear() }
        for (width, scheme) in [(320, ColorScheme.dark), (640, ColorScheme.light)] {
            let size = NSSize(width: width, height: width * 9 / 16)
            let view = NSHostingView(rootView: ScrollView {
                VideoPlayerView(item: item, isMuted: true).frame(width: size.width, height: size.height)
            }.defaultAppStorage(defaults).environment(\.colorScheme, scheme))
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let image = bitmap.representation(using: .png, properties: [:])!
            try image.write(to: directory.appendingPathComponent("poster-\(width).png"))
            window.close()
        }
    }

    // waitForPlayback：等待真实视频推进，避免仅凭调用 play 判断成功。
    static func waitForPlayback(_ player: AVPlayer) async throws {
        for _ in 0..<200 {
            if player.status == .readyToPlay && player.currentTime().seconds > 0.04 { return }
            if let error = player.currentItem?.error { throw error }
            try await Task.sleep(for: .milliseconds(25))
        }
        fatalError("临时视频未按时开始播放")
    }

    // checkIdleRelease：缩短延迟验证节能模式按需加载、回收、取消和停止。
    static func checkIdleRelease(_ url: URL) async throws {
        let surface = TestSurface()
        surface.visible = false
        var policy = VideoPlaybackPolicy()
        let session = VideoWallpaperSession(url: url, surface: surface, idleDelay: .milliseconds(80)) {}
        let player = surface.videoLayer.player!
        session.apply(policy)
        precondition(player.currentItem == nil)
        surface.visible = true
        session.apply(policy)
        try await waitForPlayback(player)
        try await Task.sleep(for: .milliseconds(420))
        let original = player.currentItem!
        surface.visible = false
        session.apply(policy)
        let position = player.currentTime().seconds
        policy.conserveResources = false
        session.apply(policy)
        try await Task.sleep(for: .milliseconds(150))
        precondition(player.currentItem === original && player.rate == 0)
        policy.conserveResources = true
        session.apply(policy)
        try await Task.sleep(for: .milliseconds(150))
        precondition(player.currentItem == nil)
        surface.visible = true
        session.apply(policy)
        precondition(player.currentItem != nil && player.currentItem !== original)
        try await waitForPlayback(player)
        precondition(player.currentTime().seconds >= position - 0.12, "重新加载后应保留播放进度")
        session.stop()
        session.apply(policy)
        precondition(player.currentItem == nil && surface.closed)
    }
}
