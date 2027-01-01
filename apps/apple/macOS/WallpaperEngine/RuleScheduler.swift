import AppKit // 屏幕与运行循环
import SwiftData // 数据访问

// RuleScheduler：规则调度与自动切换
@MainActor
final class RuleScheduler {
    static let shared = RuleScheduler() // 单例

    private var applicationTask: Task<Void, Never>? // 停止规则时取消尚未完成的合成
    private var timer: Timer? // 定时器
    private var context: ModelContext? // 上下文仅由主 actor 持有和访问
    private var loginPending = false
    private var lastAppliedAt: Date? // 上次执行时间

    private init() {}

    // start：启动调度
    func start(container: ModelContainer, login: Bool = false) {
        stop() // 先停止旧任务
        context = container.mainContext // 与素材库共享最新选择、删除结果与使用记录
        loginPending = login
        applyOnce() // 立即执行一次
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.applyOnce() // 每分钟在主 actor 上读取上下文
            }
        }
        RunLoop.main.add(timer!, forMode: .common) // 加入运行循环
        LogCenter.log("[规则] 调度器已启动") // 日志
    }

    // stop：停止调度
    func stop() {
        applicationTask?.cancel()
        applicationTask = nil
        timer?.invalidate() // 停止定时器
        timer = nil // 释放
        context = nil // 释放上下文，忽略停止后已排队的检查
    }

    // applyOnce：执行一次规则匹配
    private func applyOnce() {
        guard let context else { return } // 调度停止后不再读取数据
        let now = Date()
        guard !RotationOptions.held(at: now) else { loginPending = false; return }
        guard applicationTask == nil, !WallpaperChanges.shared.busy else { return }
        let morning = RotationOptions.morningDue(at: now)
        let login = RotationOptions.loginDue(launchedAtLogin: loginPending, at: now)
        loginPending = false
        if morning || login {
            let query = FetchDescriptor<MediaItem>(predicate: #Predicate { $0.isFavorite })
            let favorites = morning ? ((try? context.fetch(query)) ?? []) : []
            let candidates = favorites.isEmpty && login ? ((try? context.fetch(FetchDescriptor<MediaItem>())) ?? []) : favorites
            let pool = WallpaperChanges.shared.alternatives(candidates, on: nil)
            if let item = RotationOptions.candidates(pool, at: now).randomElement() {
                submit(item, screen: nil, context: context, morning: !favorites.isEmpty)
                return
            }
        }
        if let last = lastAppliedAt, now.timeIntervalSince(last) < 30 {
            return // 防止过于频繁
        }

        let rules = fetchRules(context) // 获取规则
        let activeRules = rules.filter { isRuleActive($0, at: now) } // 过滤有效规则
        let sorted = activeRules.sorted { $0.priority > $1.priority } // 按优先级排序

        guard let rule = sorted.first else { // 没有可用规则
            return
        }

        if let last = lastAppliedAt { // 根据规则间隔判断
            let minutes = rule.intervalMinutes ?? 60
            let interval = TimeInterval(max(minutes, 1) * 60)
            if now.timeIntervalSince(last) < interval {
                return
            }
        }

        apply(rule: rule, context: context) // 执行规则
    }

    private func fetchRules(_ context: ModelContext) -> [Rule] { // 读取规则
        let descriptor = FetchDescriptor<Rule>() // 描述符
        return (try? context.fetch(descriptor)) ?? [] // 返回
    }

    private func isRuleActive(_ rule: Rule, at date: Date) -> Bool { // 判断规则是否生效
        guard rule.enabled else { return false } // 必须启用

        let calendar = Calendar.current // 日历
        let weekday = calendar.component(.weekday, from: date) // 星期（1-7）
        if !rule.weekdays.isEmpty, !rule.weekdays.contains(weekday) { // 工作日限制
            return false
        }

        if let start = rule.startMinutes, let end = rule.endMinutes { // 时间段限制
            let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
            if start <= end {
                if minutes < start || minutes > end { return false }
            } else { // 跨夜
                if minutes > end && minutes < start { return false }
            }
        }

        return true
    }

    private func apply(rule: Rule, context: ModelContext) { // 执行规则
        let targetScreen = rule.scope == .screen ? rule.screenID : nil // 目标屏幕
        guard rule.scope != .screen || targetScreen != nil else {
            LogCenter.log("[规则] 未指定目标屏幕，跳过本次切换", level: .warning)
            return
        }

        let items = pickCandidates(rule: rule, context: context)
        guard let item = pickOne(rule: rule, items: items, screenID: targetScreen) else { return }
        submit(item, screen: targetScreen, context: context, morning: false)
    }

    /// 暂停只取消调度器自己的任务，不影响用户手动换图。
    func holdToday(_ hold: Bool) {
        RotationOptions.setHeld(hold)
        if hold { loginPending = false; applicationTask?.cancel() }
    }

    /// 快捷方案和高级规则共用提交入口，切换成功后才消费当天的晨间机会。
    private func submit(_ item: MediaItem, screen targetScreen: String?, context: ModelContext, morning: Bool) {
        applicationTask = Task { @MainActor in
            defer { applicationTask = nil }
            guard !Task.isCancelled, !RotationOptions.held(at: Date()) else { return }
            do {
                try await WallpaperChanges.shared.apply(item, to: targetScreen, fit: .fill, origin: .rule, in: context)
                lastAppliedAt = Date()
                if morning { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: RotationOptions.morningDone) }
                LogCenter.log("[规则] 已应用壁纸：\(item.fileURL.lastPathComponent)")
            } catch {
                if error is CancellationError { return }
                LogCenter.log("[规则] 应用失败：\(error.localizedDescription)", level: .error)
            }
        }
    }

    private func pickCandidates(rule: Rule, context: ModelContext) -> [MediaItem] { // 候选素材
        if let album = rule.album { // 有相册
            return album.items
        }
        let descriptor = FetchDescriptor<MediaItem>() // 全部素材
        return (try? context.fetch(descriptor)) ?? []
    }

    private func pickOne(rule: Rule, items: [MediaItem], screenID: String?) -> MediaItem? { // 选择素材
        guard !items.isEmpty else { return nil }

        let items = UserDefaults.standard.bool(forKey: RotationOptions.week)
            ? RotationOptions.candidates(WallpaperChanges.shared.alternatives(items, on: screenID), at: Date())
            : items
        let imageItems = items.filter { $0.type == .image }
        let videoItems = items.filter { $0.type == .video }

        let useVideo = Double.random(in: 0...1) < rule.mediaMixRatio
        let candidates: [MediaItem]
        if useVideo, !videoItems.isEmpty {
            candidates = videoItems
        } else if !imageItems.isEmpty {
            candidates = imageItems
        } else {
            candidates = items
        }

        let pool = WallpaperChanges.shared.alternatives(candidates, on: screenID)
        switch rule.randomStrategy {
        case .uniform:
            return pool.randomElement()
        case .weighted:
            return weightedRandom(from: pool)
        case .avoidRecent:
            let recentCutoff = Date().addingTimeInterval(-3600 * 24) // 24 小时
            let filtered = pool.filter { ($0.lastUsedAt ?? .distantPast) < recentCutoff }
            return (filtered.isEmpty ? pool : filtered).randomElement()
        }
    }

    private func weightedRandom(from items: [MediaItem]) -> MediaItem? { // 权重随机
        let weights = items.map { item -> Double in
            var weight = 1.0
            weight += Double(item.rating)
            if item.isFavorite { weight += 2.0 }
            return weight
        }
        let total = weights.reduce(0, +)
        let threshold = Double.random(in: 0...total)
        var sum = 0.0
        for (index, weight) in weights.enumerated() {
            sum += weight
            if threshold <= sum { return items[index] }
        }
        return items.first
    }
}

/// 按本地自然日计算暂停和晨间窗口。新增选项均默认关闭，保留原规则的调度行为。
enum RotationOptions {
    static let morning = "rotation.morningFavorites"
    static let morningDone = "rotation.morningApplied"
    static let login = "rotation.login"
    static let hold = "rotation.holdDay"
    static let week = "rotation.avoidWeek"

    /// 记录操作时间，跨午夜或重启时都用同一日历判定。
    static func setHeld(_ value: Bool, at date: Date = Date(), defaults: UserDefaults = .standard) {
        defaults.set(value ? date.timeIntervalSince1970 : 0, forKey: hold)
    }

    /// 判断当前是否属于暂停日，不按固定的 24 小时计算。
    static func held(at date: Date, defaults: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        let time = defaults.double(forKey: hold)
        return time > 0 && calendar.isDate(Date(timeIntervalSince1970: time), inSameDayAs: date)
    }

    /// 手动启动、重开主窗口以及已暂停的日期均不触发登录换图。
    static func loginDue(launchedAtLogin: Bool, at date: Date, defaults: UserDefaults = .standard) -> Bool {
        launchedAtLogin && defaults.bool(forKey: login) && !held(at: date, defaults: defaults)
    }

    /// 早晨八点至中午允许唤醒补换一次，下午打开应用不补换。
    static func morningDue(at date: Date, defaults: UserDefaults = .standard, calendar: Calendar = .current) -> Bool {
        guard defaults.bool(forKey: morning), (8..<12).contains(calendar.component(.hour, from: date)),
              !held(at: date, defaults: defaults, calendar: calendar) else { return false }
        let last = Date(timeIntervalSince1970: defaults.double(forKey: morningDone))
        return !calendar.isDate(last, inSameDayAs: date)
    }

    /// 可选的一周去重先排除最近用过的素材，全部用过时优先选最久未用的一张。
    static func candidates(_ items: [MediaItem], at date: Date, defaults: UserDefaults = .standard) -> [MediaItem] {
        guard defaults.bool(forKey: week), let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: date)
        else { return items }
        let fresh = items.filter { ($0.lastUsedAt ?? .distantPast) < cutoff }
        if !fresh.isEmpty { return fresh }
        let oldest = items.compactMap(\.lastUsedAt).min()
        return items.filter { $0.lastUsedAt == oldest }
    }
}
