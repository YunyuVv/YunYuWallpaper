import Foundation // 基础能力

/// Bing 的网络入口。壁纸内容地区由独立的 mkt 参数决定。
enum BingHost: String {
    case mainland = "cn.bing.com"
    case global = "www.bing.com"

    var alternate: BingHost { self == .mainland ? .global : .mainland }

    /// 将相对路径和两个入口的绝对地址统一到选定域名，保留原始查询参数。
    func resolve(_ path: String) -> URL? {
        guard !path.isEmpty,
              let base = URL(string: "https://\(rawValue)/"),
              let url = URL(string: path, relativeTo: base)?.absoluteURL,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), BingHost(rawValue: host) != nil,
              parts.user == nil, parts.password == nil, parts.port == nil,
              ["http", "https"].contains(parts.scheme?.lowercased() ?? "") else { return nil }
        parts.scheme = "https"
        parts.host = rawValue
        return parts.url
    }

    /// 同一张图最多尝试两个入口，离线预览使用的本地文件保持原样。
    static func candidates(for url: URL) -> [URL] {
        guard let host = BingHost(rawValue: url.host ?? ""),
              let fallback = host.alternate.resolve(url.absoluteString) else { return [url] }
        return [url, fallback]
    }
}

// BingMarketOption：Bing 市场选项
struct BingMarketOption: Identifiable, Hashable { // 市场选项模型
    let id: String // 唯一 ID
    let name: String // 展示名称
}

// BingWallpaperItem：Bing 壁纸数据
struct BingWallpaperItem: Identifiable, Hashable { // 壁纸模型
    let id: String // 唯一 ID
    let title: String // 标题
    let startDate: String // 开始日期（yyyyMMdd）
    let endDate: String? // 结束日期
    let url: URL // 1080p 图片地址
    let urlBase: String // 基础地址（用于拼接 UHD）
    let copyright: String // 版权信息
    let copyrightLink: URL? // 版权链接
    let market: String // 市场
    let isWallpaper: Bool // 是否可用作壁纸

    var displayTitle: String { // 展示标题
        if !title.isEmpty { // 有标题
            return title // 用标题
        }
        return "Bing 壁纸" // 兜底标题
    }

    var displayDate: String { // 展示日期
        guard let date = parsedDate else { return startDate } // 解析失败回退
        return displayDateFormatter.string(from: date) // 格式化日期
    }

    var fullImageURL: URL { // 1080p 图片
        url // 返回原始 url
    }

    /// 使用成功返回列表的入口拼接其他分辨率，避免切回固定域名。
    private func variant(_ resolution: String) -> URL? {
        guard !urlBase.isEmpty, let host = BingHost(rawValue: url.host ?? "") else { return nil }
        return host.resolve("\(urlBase)_\(resolution).jpg")
    }

    var uhdImageURL: URL? { variant("UHD") }

    /// 缩略图先尝试两个入口的普通图片，保留旧版无附加参数的地址和高清兜底。
    var thumbnailURLs: [URL] {
        var urls = BingHost.candidates(for: fullImageURL)
        if let legacy = variant("1920x1080"), legacy != fullImageURL {
            urls += BingHost.candidates(for: legacy)
        }
        if let uhdImageURL {
            urls += BingHost.candidates(for: uhdImageURL)
        }
        return urls
    }

    private var parsedDate: Date? { // 解析日期
        return parseDateFormatter.date(from: startDate) // 解析日期
    }

    private var parseDateFormatter: DateFormatter { // 解析格式器
        let formatter = DateFormatter() // 创建格式器
        formatter.dateFormat = "yyyyMMdd" // Bing 日期格式
        return formatter // 返回
    }

    private var displayDateFormatter: DateFormatter { // 展示格式器
        let formatter = DateFormatter() // 创建格式器
        formatter.locale = Locale(identifier: "zh_CN") // 中文区域
        formatter.dateFormat = "yyyy年M月d日" // 展示格式
        return formatter // 返回
    }
}
