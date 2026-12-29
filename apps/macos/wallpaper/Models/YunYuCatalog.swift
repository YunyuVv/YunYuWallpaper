import Foundation

/// 桌面端公开列表页，游标由服务端产生，客户端原样回传。
nonisolated struct YunYuPage: Decodable, Sendable {
    let items: [YunYuWork]
    let nextCursor: String?
}

/// 列表只引用轻量缩略图，不携带原始母版或播放器。
nonisolated struct YunYuWork: Decodable, Identifiable, Sendable {
    let id: String
    let title: String
    let categoryName: String
    let thumbnailUrl: URL
    let hasImage: Bool
    let hasVideo: Bool
}

/// 详情按用途区分预览和正式版本，防止把封面导入为壁纸。
nonisolated struct YunYuDetail: Decodable, Sendable {
    let id: String
    let title: String
    let attribution: String?
    let description: String?
    let assets: [YunYuAsset]

    var versions: [YunYuAsset] {
        assets.filter { $0.role == "image" || $0.role == "video" }
            .sorted { $0.width * $0.height > $1.width * $1.height }
    }
}

/// 以服务端规格标识版本，下载后使用内容摘要去重。
nonisolated struct YunYuAsset: Decodable, Identifiable, Sendable {
    let role: String
    let variant: String
    let url: URL
    let mimeType: String
    let width: Int
    let height: Int
    let sizeBytes: Int64
    let sha256: String
    let durationMs: Int?
    let frameRate: Float?

    var id: String { role + "/" + variant }
    var isVideo: Bool { role == "video" }
    var fileExtension: String? {
        switch (role, mimeType) {
        case ("image", "image/jpeg"): "jpg"
        case ("image", "image/png"): "png"
        case ("image", "image/webp"): "webp"
        case ("image", "image/heic"): "heic"
        case ("image", "image/avif"): "avif"
        case ("video", "video/mp4"): "mp4"
        case ("video", "video/quicktime"): "mov"
        case ("video", "video/webm"): "webm"
        default: nil
        }
    }
}

/// 分类和专题都以公开标识导航，专题额外提供可选简介。
nonisolated struct YunYuGroup: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let count: Int
    let coverUrl: URL
    let description: String?
}

/// 分类和专题各自的分页游标只用于原目录。
nonisolated struct YunYuDirectory: Decodable, Sendable {
    let items: [YunYuGroup]
    let nextCursor: String?
}

/// 打开图库一次取得四个栏目的轻量摘要。
nonisolated struct YunYuHome: Decodable, Sendable {
    let featured: [YunYuWork]
    let latest: YunYuPage
    let categories: YunYuDirectory
    let collections: YunYuDirectory
}

/// 专题作品保持服务端编排顺序。
nonisolated struct YunYuCollectionPage: Decodable, Sendable {
    let collection: YunYuGroup
    let items: [YunYuWork]
    let nextCursor: String?
}

/// 壁纸列表的时间排序，原始值与公开接口一致。
nonisolated enum YunYuOrder: String, Sendable {
    case latest, oldest
}

/// 搜索条件作为值快照传入网络层，避免请求期间读取界面状态。
nonisolated struct YunYuFilter: Equatable, Sendable {
    var keyword = ""
    var category: String?
    var order: YunYuOrder = .latest

    /// 首尾空白不参加查询，服务端按 UTF-16 长度限制关键词。
    var term: String { keyword.trimmingCharacters(in: .whitespacesAndNewlines) }
}

extension YunYuDetail {
    /// 浏览只读静态图，视频作品使用封面。
    nonisolated func poster(for work: YunYuWork) -> URL? {
        assets.first { $0.role == (work.hasImage ? "preview" : "video_cover") }?.url
    }

    /// 选择满足所有目标屏幕的最小图片，不足时优先减少放大倍数。保留仅有视频时的默认选择。
    func recommendedVersion(screens: [CGSize], fitMode: FitMode) -> YunYuAsset? {
        let choices = versions
        let images = choices.filter { !$0.isVideo && $0.fileExtension != nil }
        let targets = screens.filter { $0.width > 0 && $0.height > 0 }
        guard !targets.isEmpty, !images.isEmpty else { return images.first ?? choices.first }
        // 适应模式以先碰到的边为准，充满或拉伸时两条边都须满足。
        return images.map { asset in
            let scale = targets.reduce(CGFloat(1)) { worst, screen in
                let x = screen.width / CGFloat(asset.width)
                let y = screen.height / CGFloat(asset.height)
                return max(worst, fitMode == .fit ? min(x, y) : max(x, y))
            }
            return (asset, scale)
        }.min { lhs, rhs in
            (lhs.1, lhs.0.width * lhs.0.height, lhs.0.sizeBytes) <
            (rhs.1, rhs.0.width * rhs.0.height, rhs.0.sizeBytes)
        }?.0
    }
}

/// 固定打开预览时已加载的作品，收藏变化、后台刷新都不会改变当前浏览顺序。
nonisolated struct YunYuPreview: Identifiable {
    let id: String
    let works: [YunYuWork]
    private(set) var index: Int
    private(set) var direction = 1

    /// 推荐与最新可能包含同一作品。保留首次出现的位置，列表已更新时仍能查看点中的图。
    init(_ selected: YunYuWork, in items: [YunYuWork]) {
        var seen = Set<String>()
        let unique = items.filter { seen.insert($0.id).inserted }
        id = selected.id
        works = seen.contains(id) ? unique : [selected]
        index = works.firstIndex { $0.id == selected.id } ?? 0
    }

    var current: YunYuWork { works[index] }
    var neighbor: YunYuWork? { works.count > 1 ? works[(index + direction + works.count) % works.count] : nil }

    /// 单步循环浏览，正在下载或校验时保持当前作品和应用目标不变。
    mutating func move(_ step: Int, busy: Bool) {
        guard !busy, works.count > 1, step == -1 || step == 1 else { return }
        direction = step
        index = (index + step + works.count) % works.count
    }
}
