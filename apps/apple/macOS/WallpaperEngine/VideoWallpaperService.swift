import AppKit

// VideoWallpaperService：持有当前素材的访问权限，按屏幕编号增量维护播放实例。
@MainActor
final class VideoWallpaperService {
    static let shared = VideoWallpaperService()
    static let stateDidChange = Notification.Name("VideoWallpaperService.stateDidChange")

    private let desktop: DesktopAtmosphereService
    private let defaults: UserDefaults
    private let displays: () -> [String: CGRect]
    private let makeSurface: (CGRect) -> any VideoWallpaperSurface
    private let lowPower: () -> Bool
    private var sessions: [String: VideoWallpaperSession] = [:]
    private var observations: [(NotificationCenter, NSObjectProtocol)] = []
    private var policy = VideoPlaybackPolicy()
    private var accessToken: MediaAccessService.AccessToken?
    private var currentItem: MediaItem?
    private var fit: FitMode = .fill
    private var targetID: String?
    private var imageScreens: Set<String> = [] // 从全屏视频中单独切回图片的屏幕，重连时也不覆盖
    private var generation = 0
    private(set) var isActive = false
    private(set) var isPaused = false
    private(set) var isManuallyPaused = false

    // init：允许独立检查使用临时偏好、模拟屏幕和离屏图层。
    init(defaults: UserDefaults = .standard, displays: @escaping () -> [String: CGRect] = {
        var frames: [String: CGRect] = [:]
        for screen in NSScreen.screens { frames[ScreenHelper.screenIdentifier(screen)] = screen.frame }
        return frames
    }, makeSurface: @escaping (CGRect) -> any VideoWallpaperSurface = { DesktopVideoSurface(frame: $0) },
         lowPower: @escaping () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled },
         desktop: DesktopAtmosphereService = .shared) {
        self.desktop = desktop
        self.defaults = defaults
        self.displays = displays
        self.makeSurface = makeSurface
        self.lowPower = lowPower
        defaults.register(defaults: ["pauseVideoWhenLowPower": true, "reduceVideoPower": true])
    }

    /// 仅返回此屏幕当前拥有的播放会话，已断开的重连意图不代表正在显示。
    func playingItemID(on screenID: String) -> UUID? {
        sessions[screenID] == nil ? nil : currentItem?.id
    }

    /// 撤销只保存素材标识和播放意图，避免长期持有 SwiftData 对象或已释放的播放器。
    struct Playback: Equatable {
        let itemID: UUID
        let fit: FitMode
        let targetID: String?
        let excluded: Set<String>
        let paused: Bool

        /// 断开的目标保留重连意图，实际恢复时仍需检查屏幕可用性。
        func includes(_ id: String) -> Bool {
            (targetID == nil || targetID == id) && !excluded.contains(id)
        }
    }

    var playback: Playback? {
        guard let currentItem else { return nil }
        return Playback(itemID: currentItem.id, fit: fit, targetID: targetID, excluded: imageScreens, paused: policy.manual)
    }

    // applyVideo：先校验目标和文件，再替换旧播放。重复应用同一素材时复用现有播放进度。
    func applyVideo(item: MediaItem, fitMode: FitMode, screenID: String?, excluding: Set<String> = []) throws {
        let frames = targets(screenID).filter { !excluding.contains($0.key) }
        guard !frames.isEmpty else {
            throw NSError(domain: "VideoWallpaper", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有可用的目标屏幕"])
        }
        let token = try open(item)
        if currentItem?.id != item.id || accessToken?.url != token.url {
            removeSessions()
            accessToken?.stopAccess()
            accessToken = token
            policy.manual = false
        } else {
            token.stopAccess()
        }
        currentItem = item
        fit = fitMode
        targetID = screenID
        imageScreens = excluding
        if observations.isEmpty { startObserving() }
        reconcile(frames)
        LogCenter.log("[视频壁纸] 已应用 \(item.fileURL.lastPathComponent)，共 \(sessions.count) 个屏幕")
    }

    // open：书签解析可能回退到原路径，确认实际文件可读后才持有令牌。
    private func open(_ item: MediaItem) throws -> MediaAccessService.AccessToken {
        let token = try MediaAccessService.beginAccess(for: item)
        guard FileManager.default.isReadableFile(atPath: token.url.path) else {
            token.stopAccess()
            throw NSError(domain: "VideoWallpaper", code: 2, userInfo: [NSLocalizedDescriptionKey: "视频文件不存在或无法读取"])
        }
        return token
    }

    // targets：指定显示器不存在时返回空集合，不把单屏请求扩大到所有显示器。
    private func targets(_ id: String?) -> [String: CGRect] {
        let all = displays()
        guard let id else { return all }
        guard let frame = all[id] else { return [:] }
        return [id: frame]
    }

    // refreshDisplays：临时拔屏时仅保留重连意图，显式停止后忽略所有过期事件。
    private func refreshDisplays() {
        guard let currentItem else { return }
        let frames = targets(targetID).filter { !imageScreens.contains($0.key) }
        if frames.isEmpty {
            removeSessions()
            accessToken?.stopAccess()
            accessToken = nil
            updatePlayback()
            return
        }
        if accessToken == nil {
            do { accessToken = try open(currentItem) }
            catch {
                LogCenter.log("[视频壁纸] 重连失败：\(error.localizedDescription)", level: .error)
                stopAll()
                return
            }
        }
        reconcile(frames)
    }

    // reconcile：只销毁已移除屏幕的实例，原有窗口原地调整，其余屏幕按需创建。
    private func reconcile(_ frames: [String: CGRect]) {
        guard let accessToken else { return }
        for id in sessions.keys.filter({ frames[$0] == nil }) {
            sessions.removeValue(forKey: id)?.stop()
        }
        for (id, frame) in frames {
            if sessions[id] == nil {
                sessions[id] = VideoWallpaperSession(url: accessToken.url, surface: makeSurface(frame)) { [weak self] in
                    self?.updatePlayback()
                }
            }
            sessions[id]?.update(frame: frame, fit: fit)
        }
        if let currentItem, CurrentWallpaperStore.shared.currentItemID != currentItem.id, imageScreens.isEmpty || CurrentWallpaperStore.shared.currentItemID == nil {
            CurrentWallpaperStore.shared.setCurrent(item: currentItem)
        }
        updatePlayback()
    }

    // updatePlayback：自动暂停与手动暂停分别计算，只有对外状态变化时通知菜单栏。
    private func updatePlayback() {
        policy.lowPower = lowPower()
        policy.automaticPause = defaults.bool(forKey: "pauseVideoWhenLowPower")
        policy.conserveResources = defaults.bool(forKey: "reduceVideoPower")
        for session in sessions.values { session.apply(policy) }
        let active = !sessions.isEmpty
        let paused = active && !sessions.values.contains { $0.wantsPlayback }
        let manual = active && policy.manual
        guard active != isActive || paused != isPaused || manual != isManuallyPaused else { return }
        if active != isActive {
            desktop.setVideoActive(active)
            if !active && CurrentWallpaperStore.shared.currentType == MediaType.video.rawValue {
                CurrentWallpaperStore.shared.clear()
            }
        }
        isActive = active
        isPaused = paused
        isManuallyPaused = manual
        NotificationCenter.default.post(name: Self.stateDidChange, object: self)
    }

    // pauseAll：手动暂停跨屏幕重排和系统唤醒保留。
    func pauseAll() {
        guard isActive else { return }
        policy.manual = true
        updatePlayback()
    }

    // resumeAll：仅解除手动暂停，不绕过休眠、遮挡及低电量策略。
    func resumeAll() {
        guard isActive else { return }
        policy.manual = false
        updatePlayback()
    }

    // removeSessions：先移除所有窗口回调，再释放素材的安全访问权限。
    private func removeSessions() {
        for session in sessions.values { session.stop() }
        sessions.removeAll()
    }

    /// 单屏设置图片只撤下目标屏幕的视频，其他显示器保留播放器和已播放进度。
    func stopForImage(on screenID: String?) {
        guard currentItem != nil else { return }
        guard let screenID else { stopAll(); return }
        if let targetID {
            if screenID == targetID { stopAll() }
            return
        }
        imageScreens.insert(screenID)
        sessions.removeValue(forKey: screenID)?.stop()
        if sessions.isEmpty { stopAll() }
        else { updatePlayback() }
    }

    // stopIfUsing：删除素材时同时取消已拔出屏幕的重连意图，不影响其他素材的播放。
    func stopIfUsing(_ itemID: UUID) {
        if currentItem?.id == itemID { stopAll() }
    }

    // stopAll：结束播放和重连意图，使下一次屏幕变化无法重新启动旧视频。
    func stopAll() {
        guard currentItem != nil else { return }
        generation += 1
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
        currentItem = nil
        targetID = nil
        imageScreens.removeAll()
        removeSessions()
        accessToken?.stopAccess()
        accessToken = nil
        policy = VideoPlaybackPolicy()
        updatePlayback()
        LogCenter.log("[视频壁纸] 已停止并释放播放资源")
    }

    // startObserving：事件驱动，分别跟踪系统睡眠、显示器睡眠与用户会话。
    private func startObserving() {
        observe(NSApplication.didChangeScreenParametersNotification) { $0.refreshDisplays() }
        observe(.NSProcessInfoPowerStateDidChange) { $0.updatePlayback() }
        observe(UserDefaults.didChangeNotification, object: defaults) { $0.updatePlayback() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.activeSpaceDidChangeNotification, center: workspace) { $0.updatePlayback() }
        observe(NSWorkspace.willSleepNotification, center: workspace) { $0.policy.systemAsleep = true; $0.updatePlayback() }
        observe(NSWorkspace.didWakeNotification, center: workspace) { $0.policy.systemAsleep = false; $0.refreshDisplays() }
        observe(NSWorkspace.screensDidSleepNotification, center: workspace) { $0.policy.displaysAsleep = true; $0.updatePlayback() }
        observe(NSWorkspace.screensDidWakeNotification, center: workspace) { $0.policy.displaysAsleep = false; $0.refreshDisplays() }
        observe(NSWorkspace.sessionDidResignActiveNotification, center: workspace) { $0.policy.inactiveSession = true; $0.updatePlayback() }
        observe(NSWorkspace.sessionDidBecomeActiveNotification, center: workspace) { $0.policy.inactiveSession = false; $0.refreshDisplays() }
    }

    // observe：主队列按通知顺序处理，停止前排队的回调不能跨代修改状态。
    private func observe(_ name: Notification.Name, center: NotificationCenter = .default, object: Any? = nil,
                         action: @escaping @MainActor @Sendable (VideoWallpaperService) -> Void) {
        let token = center.addObserver(forName: name, object: object, queue: .main) { [weak self, generation] _ in
            MainActor.assumeIsolated {
                guard let self, generation == self.generation, self.currentItem != nil else { return }
                action(self)
            }
        }
        observations.append((center, token))
    }
}
