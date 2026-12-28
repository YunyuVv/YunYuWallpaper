import AppKit
import ImageIO

/// 按网络出口选择 Bing 入口，单个素材库复用短期结果，不启动后台探测。
@MainActor
final class BingWallpaperService {
    private static let regionURL = URL(string: "https://gspe1-ssl.ls.apple.com/pep/gcc")!
    private var route: (host: BingHost, expiry: ContinuousClock.Instant)?
    private let request: (URLRequest) async throws -> (Data, URLResponse)

    /// 允许独立检查注入响应，避免测试依赖当前网络位置。
    init(request: @escaping (URLRequest) async throws -> (Data, URLResponse) = {
        if $0.url == BingWallpaperService.regionURL {
            // 地区探测不共用磁盘缓存、Cookie 或凭据，结束后释放临时会话。
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            return try await session.data(for: $0)
        }
        return try await URLSession.shared.data(for: $0)
    }) {
        self.request = request
    }

    /// Apple 接口仅返回出口地区码，超时或格式异常时沿用原有国际入口。
    private func preferredHost(refresh: Bool) async throws -> BingHost {
        if !refresh, let route, route.expiry > .now { return route.host }
        var probe = URLRequest(url: Self.regionURL,
                               cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        probe.httpShouldHandleCookies = false
        do {
            let data = try await fetchData(probe)
            let code = String(decoding: data, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard code.utf8.count == 2, code.utf8.allSatisfy({ (65...90).contains($0) }) else {
                throw URLError(.cannotParseResponse)
            }
            let host: BingHost = code == "CN" ? .mainland : .global
            route = (host, .now + .seconds(600))
            return host
        } catch {
            if error is CancellationError { throw error }
            route = (.global, .now + .seconds(60))
            LogCenter.log("[Bing] 网络地区检测不可用，先尝试国际入口", level: .warning)
            return .global
        }
    }

    /// 入口不可达、响应异常或列表为空时仅换域名，保持用户选择的地区和日期。
    func fetchWallpapers(market: String, index: Int, count: Int, refreshRoute: Bool = false) async throws -> [BingWallpaperItem] {
        let preferred = try await preferredHost(refresh: refreshRoute)
        do {
            return try await archive(host: preferred, market: market, index: index, count: count)
        } catch {
            if error is CancellationError { throw error }
            LogCenter.log("[Bing] \(preferred.rawValue) 拉取失败（\(error.localizedDescription)），尝试 \(preferred.alternate.rawValue)", level: .warning)
            let items = try await archive(host: preferred.alternate, market: market, index: index, count: count)
            route = (preferred.alternate, .now + .seconds(60))
            return items
        }
    }

    /// 将本次成功的入口传给图片和相对版权链接，避免后续请求跨域名。
    private func archive(host: BingHost, market: String, index: Int, count: Int) async throws -> [BingWallpaperItem] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host.rawValue
        components.path = "/HPImageArchive.aspx"
        components.queryItems = [
            URLQueryItem(name: "format", value: "js"),
            URLQueryItem(name: "idx", value: String(index)),
            URLQueryItem(name: "n", value: String(count)),
            URLQueryItem(name: "mkt", value: market)
        ]
        guard let url = components.url else { throw URLError(.badURL) }
        let data = try await fetchData(URLRequest(url: url, timeoutInterval: 8))
        let decoded = try JSONDecoder().decode(BingArchiveResponse.self, from: data)
        let items = decoded.images.compactMap { image -> BingWallpaperItem? in
            guard let fullURL = host.resolve(image.url) else { return nil }
            let link = image.copyrightlink.flatMap { path -> URL? in
                if let relative = host.resolve(path) { return relative }
                guard let link = URL(string: path), ["https", "http"].contains(link.scheme ?? ""),
                      link.host != nil else { return nil }
                return link
            }
            let id = makeID(urlBase: image.urlbase, startDate: image.startdate)
            return BingWallpaperItem( // 创建模型
                id: id, // 唯一 ID
                title: image.title ?? "", // 标题
                startDate: image.startdate, // 开始日期
                endDate: image.enddate, // 结束日期
                url: fullURL, // 1080p
                urlBase: image.urlbase, // 基础地址
                copyright: image.copyright, // 版权信息
                copyrightLink: link, // 版权链接
                market: market, // 市场
                isWallpaper: image.wp ?? true // 是否壁纸
            )
        }
        guard !items.isEmpty else { throw URLError(.cannotParseResponse) }
        return items
    }

    // makeID：生成稳定 ID
    private func makeID(urlBase: String, startDate: String) -> String { // 生成 ID
        let name = urlBase.replacingOccurrences(of: "/th?id=", with: "") // 去掉前缀
        let clean = name.split(separator: "&").first.map(String.init) ?? name // 去掉参数
        return "\(startDate)_\(clean)" // 组合 ID
    }

    /// 预览和保存共用同一顺序，先尝试同分辨率的备用入口，再从 4K 降到普通图。
    func downloadImage(for item: BingWallpaperItem, preferUHD: Bool) async throws -> (data: Data, usedUHD: Bool) {
        var urls = [(url: item.fullImageURL, uhd: false)]
        if preferUHD, let uhd = item.uhdImageURL { urls.insert((uhd, true), at: 0) }
        var lastError: Error = URLError(.cannotDecodeContentData)
        for variant in urls {
            for url in BingHost.candidates(for: variant.url) {
                do {
                    let data = try await fetchData(URLRequest(url: url, timeoutInterval: 15))
                    // 只检查图片源信息，避免将 HTTP 200 的拦截页面保存成 JPG。
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          CGImageSourceGetCount(source) > 0 else { throw URLError(.cannotDecodeContentData) }
                    return (data, variant.uhd)
                } catch {
                    if error is CancellationError { throw error }
                    lastError = error
                }
            }
        }
        throw lastError
    }

    /// 使用与保存相同的回退策略，窗口布局与预览视图共享解码结果。
    func previewImage(for item: BingWallpaperItem, preferUHD: Bool) async -> NSImage? {
        do {
            let result = try await downloadImage(for: item, preferUHD: preferUHD)
            return NSImage(data: result.data)
        } catch is CancellationError {
            return nil
        } catch {
            LogCenter.log("[Bing] 预览加载失败：\(error.localizedDescription)", level: .warning)
            return nil
        }
    }

    /// 统一校验网络状态，在请求前后检查取消，防止旧结果覆盖新页面。
    private func fetchData(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await self.request(request)
        } catch {
            try Task.checkCancellation()
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw error
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "BingWallpaperService", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "请求失败：HTTP \(http.statusCode)"])
        }
        return data
    }
}

// BingArchiveResponse：接口返回结构
private struct BingArchiveResponse: Decodable { // 解码结构
    let images: [BingArchiveImage] // 图片列表
}

// BingArchiveImage：单条图片信息
private struct BingArchiveImage: Decodable { // 解码模型
    let url: String // 1080p 路径
    let urlbase: String // 基础路径
    let title: String? // 标题
    let startdate: String // 开始日期
    let enddate: String? // 结束日期
    let copyright: String // 版权
    let copyrightlink: String? // 版权链接
    let wp: Bool? // 是否可用作壁纸
}
