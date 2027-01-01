import Foundation
import SwiftData

/// 发现页只使用公开首页的两个作品列表，不另行翻页或预取原文件。
enum DiscoverySelection {
    /// 合并推荐和最新上架，同一作品的不同版本在每个分区只占一个位置。
    static func candidates(_ home: YunYuHome) -> [YunYuWork] {
        uniqueWorks(home.featured + home.latest.items)
    }

    /// 从不同排列的候选中统一过滤测试图、无成品的作品和重复项。
    private static func uniqueWorks(_ works: [YunYuWork]) -> [YunYuWork] {
        var seen = Set<String>()
        return works.filter {
            // 仅在自动推荐中跳过明确标注为勿上架的验收样图，图库和用户收藏仍按原目录展示。
            ($0.hasImage || $0.hasVideo) && !$0.title.contains("勿上架") && seen.insert($0.id).inserted
        }
    }

    /// 优先按上架顺序展示动态作品。只排除同一图库已下载的视频，图片版本和个人视频不占用名额。
    static func onlineVideos(_ home: YunYuHome, local: [MediaItem], source: String) -> [YunYuWork] {
        let downloaded = Set(local.compactMap { $0.type == .video ? $0.catalogKey : nil })
        return uniqueWorks(home.latest.items + home.featured).filter {
            $0.hasVideo && !downloaded.contains(source + "|" + $0.id)
        }
    }

    /// 同一自然日使用稳定的顺序，按本地日历轮换第一张。
    static func daily(_ home: YunYuHome?, day: Date, calendar: Calendar = .current) -> [YunYuWork] {
        guard let home else { return [] }
        let candidates = candidates(home)
        guard !candidates.isEmpty else { return [] }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: 0)),
                                          to: calendar.startOfDay(for: day)).day ?? 0
        // 有运营精选时只在精选内轮换主图，最新作品用于补位。
        let featured = Set(home.featured.map(\.id))
        let count = candidates.prefix { featured.contains($0.id) }.count
        let pool = count > 0 ? count : candidates.count
        let offset = ((days % pool) + pool) % pool
        return Array((candidates[offset..<pool] + candidates.prefix(offset) + candidates.dropFirst(pool)).prefix(6))
    }

    /// 以五个本地时段匹配作品名和分类，完全在设备内计算。
    static func atmosphere(_ hour: Int) -> [String] {
        switch hour {
        case 5..<8: ["晨", "雾", "日出", "山林", "曙光"]
        case 8..<12: ["蓝天", "草", "自然", "绿", "晴"]
        case 12..<17: ["海", "夏", "动漫", "二次元", "午后"]
        case 17..<20: ["夕", "落日", "晚霞", "黄昏", "城市"]
        default: ["星", "月", "夜", "暗", "深色", "极简"]
        }
    }

    /// 仅从已加载首页挑选与本机偏好或时段相关的作品。相同分数沿用目录顺序。
    static func recommendations(_ home: YunYuHome, items: [MediaItem], favorites: [YunYuFavorite],
                                source: String, hour: Int) -> [YunYuWork] {
        let saved = favorites.filter { $0.source == source }
        let local = distinctFavorites(items, source: source)
        var excluded = Set(saved.map(\.key))
        var preferences = saved.flatMap { [$0.categoryName, $0.title] }
        for item in local {
            if let key = item.catalogKey, !excluded.insert(key).inserted { continue }
            preferences += item.tags.split(whereSeparator: { ",，、".contains($0) })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "云屿图库" }
            preferences.append(item.discoveryTitle)
        }
        let words = atmosphere(hour)
        let interests = Dictionary(grouping: preferences, by: { $0 }).mapValues(\.count)
        let themes = [5, 8, 12, 17, 20].flatMap { atmosphere($0) }.filter { word in
            preferences.contains { $0.contains(word) }
        }
        return candidates(home).compactMap { work -> (YunYuWork, Int)? in
            guard !excluded.contains(source + "|" + work.id) else { return nil }
            let text = work.title + work.categoryName
            let category = min(3, interests[work.categoryName] ?? 0)
            let score = category * 3 + (themes.contains(where: { text.contains($0) }) ? 2 : 0)
                + (words.contains(where: { text.contains($0) }) ? 4 : 0)
            return score > 0 ? (work, score) : nil
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// 不跨调试和正式图库计算偏好，未关联的个人素材仍参与推荐。
    private static func distinctFavorites(_ items: [MediaItem], source: String) -> [MediaItem] {
        DesktopFavorites.distinct(items.filter { $0.isFavorite && ($0.catalogKey?.hasPrefix(source + "|") ?? true) })
    }

    /// 当前用户手动选定的素材优先，避免迟到的在线响应覆盖正在看的本地图。
    static func selected(in works: [YunYuWork], id: String?, local: Bool, offline: Bool) -> YunYuWork? {
        guard !local else { return nil }
        return works.first { $0.id == id } ?? (offline ? nil : works.first)
    }

    /// 同一张图在多屏历史中可能出现多次，首页只保留最近一次成功使用的位置。
    static func recent(_ history: [History]) -> [MediaItem] {
        var seen = Set<UUID>()
        return history.compactMap(\.media).filter { seen.insert($0.id).inserted }
    }

    /// 只在所有目标屏幕均使用同一素材时标记使用中，单屏断开时不扩大作用范围。
    static func current(_ displays: [DesktopSummary], target: String) -> UUID? {
        let selected = displays.filter { target == "all" || $0.id == target }
        guard let id = selected.first?.itemID, selected.allSatisfy({ $0.itemID == id }) else { return nil }
        return id
    }
}

/// 固定本次下载的作品、显示器和适配方式。中途切换目标或取消时不再提交桌面操作。
final class DiscoveryDownload: Identifiable {
    let id = UUID()
    let work: YunYuWork
    let transfer = YunYuTransfer()
    let screenID: String
    let fitMode: FitMode
    let sizes: [CGSize]
    private let screenIDs: Set<String>
    private let preferVideo: Bool

    /// 用户点击时记录屏幕像素尺寸，按桌面端的规格策略选择静态图或纯视频。
    init(work: YunYuWork, target: YunYuDisplayTarget, preferVideo: Bool = false) {
        self.preferVideo = preferVideo && work.hasVideo
        self.work = work
        screenID = target.screenID
        fitMode = target.fitMode
        sizes = target.pixelSizes
        screenIDs = target.selectedIDs
        transfer.start(.apply)
    }

    /// 只接受当前作品展示的媒体类型，绝不将视频封面或已被替换的媒体类型设为壁纸。
    func version(in detail: YunYuDetail) throws -> YunYuAsset {
        guard detail.id == work.id,
              let version = detail.recommendedVersion(screens: sizes, fitMode: fitMode, preferVideo: preferVideo),
              version.isVideo == (preferVideo || !work.hasImage), version.fileExtension != nil else { throw YunYuError.withdrawn }
        return version
    }

    /// 每次从缓存首页设置前重新核验作品，复用下载校验、取消及本地去重链路。
    func run(service: YunYuCatalogService, context: ModelContext, target: YunYuDisplayTarget, directory: URL? = nil,
             onApply: (MediaItem) -> Void) async throws {
        guard let job = transfer.request else { return }
        let detail = try await service.detail(for: work)
        guard !Task.isCancelled, transfer.request == job else { return }
        let asset = try version(in: detail)
        await transfer.run(job, asset: asset, work: work, service: service, context: context, directory: directory) { item in
            guard target.screenID == screenID, target.fitMode == fitMode, target.pixelSizes == sizes,
                  target.selectedIDs == screenIDs, target.screen != nil else { return }
            onApply(item)
        }
    }
}

/// 空库内置图只在用户明确收藏或应用后复制，避免桌面长期引用可移动的应用包。
enum DiscoverySample {
    static let title = "风过青丘"
    static let url = Bundle.main.url(forResource: "hills", withExtension: "jpg")

    /// 未入库的临时模型仅供现有缩略图和预览组件读取。
    static func preview() -> MediaItem? {
        guard let url else { return nil }
        return MediaItem(type: .image, fileURL: url, width: 1920, height: 1080)
    }

    /// 仅保留用户实际选择的内置图，文件名冲突时由导入服务分配新路径。
    static func retain(_ item: MediaItem, in context: ModelContext, directory: URL? = nil) throws {
        guard let url, item.fileURL == url else { return }
        let root = try directory ?? MediaImportService.appMediaDirectory()
        let destination = try MediaImportService.copyToAppLibraryIfNeeded(from: url, directory: root, name: title)
        item.fileURL = destination
        item.sizeBytes = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init)
        context.insert(item)
        do {
            try context.save()
        } catch {
            context.delete(item)
            item.fileURL = url
            throw error
        }
    }

    /// 首页与大图预览共用收藏操作，失败时恢复爱心状态。
    static func toggleFavorite(_ item: MediaItem, in context: ModelContext) throws {
        try retain(item, in: context)
        try DesktopFavorites.set([item], value: !item.isFavorite, context: context)
    }
}

extension MediaItem {
    /// 本地文件只移除末尾的常见出图规格，保留原始路径、标签和搜索语义。
    @MainActor var discoveryTitle: String {
        if fileURL == DiscoverySample.url { return DiscoverySample.title }
        let original = fileURL.deletingPathExtension().lastPathComponent
        let name = original.replacing(/(?i)(?:[-_ ]+(?:[0-9]{3,5}[x×][0-9]{3,5}|[248]k|[0-9]{3,4}p|[0-9]{2,3}fps|h\.?26[45]|hevc|avc|循环|(?:19|20)\d{2}[-_]?(?:0[1-9]|1[0-2])[-_]?(?:0[1-9]|[12]\d|3[01])(?:[-_ ]?\d{6})?))+$/, with: "")
        return name.isEmpty ? original : name
    }
}
