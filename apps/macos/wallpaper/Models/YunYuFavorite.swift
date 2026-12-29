import Foundation
import SwiftData

/// 在线收藏是作品快照，不创建本地素材。不同图库中的同名作品互不影响。
@Model
final class YunYuFavorite {
    @Attribute(.unique) var key: String
    var source: String
    var slug: String
    var title: String
    var categoryName: String
    var thumbnail: URL
    var hasImage: Bool
    var hasVideo: Bool
    var addedAt: Date

    /// 按图库和作品标识保存，任何分辨率的收藏都指向同一作品。
    init(work: YunYuWork, source: String) {
        key = source + "|" + work.id
        self.source = source
        slug = work.id
        title = work.title
        categoryName = work.categoryName
        thumbnail = work.thumbnailUrl
        hasImage = work.hasImage
        hasVideo = work.hasVideo
        addedAt = Date()
    }

    /// 断网或下架后仍可按收藏时的标题和分类浏览，并可随时取消收藏。
    var work: YunYuWork {
        YunYuWork(id: slug, title: title, categoryName: categoryName, thumbnailUrl: thumbnail,
                  hasImage: hasImage, hasVideo: hasVideo)
    }

    /// 在线筛选沿用本地类型选择，搜索同时匹配标题、分类和作品标识。
    func matches(_ text: String, type: MediaType?) -> Bool {
        if type == .image && !hasImage || type == .video && !hasVideo { return false }
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [title, categoryName, slug].contains { $0.localizedStandardContains(term) }
    }

    /// 按唯一键重新查询并提交，避免快速点击时依赖尚未刷新的界面状态。
    static func toggle(_ work: YunYuWork, source: String, context: ModelContext) throws {
        let key = source + "|" + work.id
        let query = FetchDescriptor<YunYuFavorite>(predicate: #Predicate { $0.key == key })
        if let existing = try context.fetch(query).first {
            context.delete(existing)
        } else {
            context.insert(YunYuFavorite(work: work, source: source))
        }
        try context.save()
    }
}
