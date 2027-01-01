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
    private var plan = Playback()
    private var materials: [UUID: MediaItem] = [:]
    private var tokens: [UUID: MediaAccessService.AccessToken] = [:]
    private var playing: [String: UUID] = [:]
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
        playing[screenID]
    }

    /// 每块屏幕独立保存视频和填充方式，撤销记录不持有播放器或数据库对象。
    struct Assignment: Equatable {
        let itemID: UUID
        let fit: FitMode
    }

    /// 全屏设置作为新显示器的默认值。单屏覆盖和已切回图片的例外在拔插后仍然有效。
    struct Playback: Equatable {
        var fallback: Assignment?
        var overrides: [String: Assignment] = [:]
        var excluded: Set<String> = []
        var inherited: Set<String> = []
        var paused = false

        /// 已明确指定静态壁纸的显示器不继承全屏视频。
        func assignment(on id: String) -> Assignment? {
            excluded.contains(id) ? nil : overrides[id] ?? fallback
        }

        var itemIDs: Set<UUID> {
            var ids = Set(overrides.values.map(\.itemID))
            if let fallback { ids.insert(fallback.itemID) }
            return ids
        }

        /// 只清除目标屏幕，避免删除某个视频后意外重新播放旧的默认视频。
        mutating func remove(_ id: String) {
            overrides[id] = nil
            if fallback != nil { excluded.insert(id) }
        }
    }

    var playback: Playback? { materials.isEmpty ? nil : plan }

    /// 先检查目标和新文件，单屏设置复用其他屏幕原有的播放器和进度。
    func applyVideo(item: MediaItem, fitMode: FitMode, screenID: String?) throws {
        let frames = displays()
        guard !frames.isEmpty, screenID.map({ frames[$0] != nil }) ?? true else {
            throw NSError(domain: "VideoWallpaper", code: 1, userInfo: [NSLocalizedDescriptionKey: "没有可用的目标屏幕"])
        }
        let target = Assignment(itemID: item.id, fit: fitMode)
        var next = plan
        if let screenID {
            next.excluded.remove(screenID)
            next.overrides[screenID] = next.fallback == target ? nil : target
        } else {
            next = Playback(fallback: target, paused: plan.paused && plan.itemIDs.contains(item.id))
        }
        var items = materials
        items[item.id] = item
        let token = try open(item)
        adopt(token, for: item.id)
        install(next, items: items, frames: frames)
        if CurrentWallpaperStore.shared.currentItemID != item.id {
            CurrentWallpaperStore.shared.setCurrent(item: item)
        }
        LogCenter.log("[视频壁纸] 已应用 \(item.fileURL.lastPathComponent)，共 \(sessions.count) 个屏幕")
    }

    /// 撤销恢复图片期间持续持有视频访问权。中途取消或任一文件不可读时自动释放已取得的权限。
    @MainActor final class PreparedPlayback {
        fileprivate let plan: Playback
        fileprivate var items: [UUID: MediaItem] = [:]
        fileprivate var tokens: [UUID: MediaAccessService.AccessToken] = [:]

        /// 仅供服务内部构造，外部持有到图片恢复完毕。
        fileprivate init(_ plan: Playback) { self.plan = plan }

        /// 已交接给播放服务的令牌由播放会话统一释放。
        isolated deinit {
            for token in tokens.values { token.stopAccess() }
        }
    }

    /// 撤销前一次性验证全部所需视频，防止恢复到一半才发现另一块屏幕的文件已经丢失。
    func prepareRestore(_ playback: Playback, items: [MediaItem]) throws -> PreparedPlayback {
        let ids = playback.itemIDs
        let prepared = PreparedPlayback(playback)
        for item in items where ids.contains(item.id) && item.type == .video {
            prepared.tokens[item.id] = try open(item)
            prepared.items[item.id] = item
        }
        guard prepared.items.count == ids.count else {
            throw NSError(domain: "VideoWallpaper", code: 3, userInfo: [NSLocalizedDescriptionKey: "原视频不可用。"])
        }
        return prepared
    }

    /// 只在确认原桌面可恢复后提交播放配置，保留未变更屏幕的进度。
    func restore(_ prepared: PreparedPlayback?) {
        guard let prepared else { stopAll(); return }
        for (id, token) in prepared.tokens { adopt(token, for: id) }
        prepared.tokens.removeAll()
        install(prepared.plan, items: prepared.items, frames: displays())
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

    /// 同一文件在多屏间共享访问权限。书签解析到新地址时只重建受影响的会话。
    private func adopt(_ token: MediaAccessService.AccessToken, for id: UUID) {
        if tokens[id]?.url == token.url { token.stopAccess(); return }
        for screen in playing.keys.filter({ playing[$0] == id }) {
            sessions.removeValue(forKey: screen)?.stop()
        }
        tokens.updateValue(token, forKey: id)?.stopAccess()
    }

    /// 收敛到最新播放目标，未连接的显示器只保留素材引用，不占用文件和解码资源。
    private func install(_ next: Playback, items: [UUID: MediaItem], frames: [String: CGRect]) {
        let ids = next.itemIDs
        guard !ids.isEmpty else { stopAll(); return }
        plan = next
        policy.manual = next.paused
        materials = items.filter { ids.contains($0.key) }
        if observations.isEmpty { startObserving() }
        reconcile(frames)
    }

    /// 插拔显示器只影响对应的会话。某个重连文件不可用时不停止其他视频。
    private func refreshDisplays() {
        reconcile(displays())
    }

    /// 按屏幕比较前后素材，仅在素材变更时替换播放器，调整尺寸和填充方式时保持播放。
    private func reconcile(_ frames: [String: CGRect]) {
        if plan.fallback != nil {
            // 已断开的屏幕仍可重连。所有继承该视频的屏幕都改成单独设置后，释放默认视频。
            plan.inherited.formUnion(frames.keys)
            plan.inherited.subtract(plan.excluded)
            plan.inherited.subtract(plan.overrides.keys)
            if plan.inherited.isEmpty {
                plan.fallback = nil
                plan.excluded.removeAll()
                let remaining = plan.itemIDs
                if remaining.isEmpty { stopAll(); return }
                materials = materials.filter { remaining.contains($0.key) }
            }
        }
        let previous = playing
        var active: [String: UUID] = [:]
        for (id, frame) in frames {
            guard let target = plan.assignment(on: id), let item = materials[target.itemID] else { continue }
            if tokens[item.id] == nil {
                do { tokens[item.id] = try open(item) }
                catch {
                    LogCenter.log("[视频壁纸] 重连失败：\(error.localizedDescription)", level: .error)
                    continue
                }
            }
            guard let token = tokens[item.id] else { continue }
            if playing[id] != item.id { sessions.removeValue(forKey: id)?.stop() }
            if sessions[id] == nil {
                sessions[id] = VideoWallpaperSession(url: token.url, surface: makeSurface(frame)) { [weak self] in
                    self?.updatePlayback()
                }
            }
            sessions[id]?.update(frame: frame, fit: target.fit)
            active[id] = item.id
        }
        for id in sessions.keys.filter({ active[$0] == nil }) {
            sessions.removeValue(forKey: id)?.stop()
        }
        playing = active
        let used = Set(active.values)
        CurrentWallpaperStore.shared.updateVideos(used)
        for id in tokens.keys.filter({ !used.contains($0) }) {
            tokens.removeValue(forKey: id)?.stopAccess()
        }
        let store = CurrentWallpaperStore.shared
        let needsCurrent = store.currentItemID.map { store.currentType == MediaType.video.rawValue && !used.contains($0) } ?? true
        if needsCurrent, let screen = active.keys.min(), let id = active[screen], let item = materials[id] {
            store.setCurrent(item: item)
        }
        updatePlayback(screensChanged: previous != playing)
    }

    // updatePlayback：自动暂停与手动暂停分别计算，只有对外状态变化时通知菜单栏。
    private func updatePlayback(screensChanged: Bool = false) {
        policy.lowPower = lowPower()
        policy.automaticPause = defaults.bool(forKey: "pauseVideoWhenLowPower")
        policy.conserveResources = defaults.bool(forKey: "reduceVideoPower")
        for session in sessions.values { session.apply(policy) }
        let active = !sessions.isEmpty
        let paused = active && !sessions.values.contains { $0.wantsPlayback }
        let manual = active && policy.manual
        guard screensChanged || active != isActive || paused != isPaused || manual != isManuallyPaused else { return }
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
        plan.paused = true
        policy.manual = true
        updatePlayback()
    }

    // resumeAll：仅解除手动暂停，不绕过休眠、遮挡及低电量策略。
    func resumeAll() {
        guard isActive else { return }
        plan.paused = false
        policy.manual = false
        updatePlayback()
    }

    /// 单屏设置图片只撤下目标屏幕的视频，其他显示器保留播放器和已播放进度。
    func stopForImage(on screenID: String?) {
        guard playback != nil else { return }
        guard let screenID else { stopAll(); return }
        var next = plan
        next.remove(screenID)
        install(next, items: materials, frames: displays())
    }

    /// 移除素材时一并取消该素材的重连意图，其他独立视频照常播放。
    func stopIfUsing(_ itemID: UUID) {
        guard materials[itemID] != nil else { return }
        var next = plan
        if next.fallback?.itemID == itemID {
            next.fallback = nil
            next.inherited.removeAll()
            next.excluded.removeAll()
        }
        for (id, assignment) in plan.overrides where assignment.itemID == itemID { next.remove(id) }
        install(next, items: materials, frames: displays())
    }

    /// 显式停止后先关闭所有会话，再释放共享的文件权限和屏幕监听。
    func stopAll() {
        guard playback != nil else { return }
        generation += 1
        for (center, token) in observations { center.removeObserver(token) }
        observations.removeAll()
        plan = Playback()
        materials.removeAll()
        for session in sessions.values { session.stop() }
        sessions.removeAll()
        playing.removeAll()
        CurrentWallpaperStore.shared.updateVideos([])
        for token in tokens.values { token.stopAccess() }
        tokens.removeAll()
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
                guard let self, generation == self.generation, self.playback != nil else { return }
                action(self)
            }
        }
        observations.append((center, token))
    }
}
