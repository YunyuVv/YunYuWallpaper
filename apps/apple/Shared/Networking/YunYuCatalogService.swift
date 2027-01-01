import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Synchronization

/// 公开接口错误只呈现可操作的信息，不记录完整的资源地址。
nonisolated enum YunYuError: LocalizedError {
    case invalidAddress, unavailable, withdrawn, invalidFile, unsupported
    /// 系统网络错误可能跟随运行环境显示英文，统一为可直接重试的中文提示。
    static func message(for error: Error) -> String {
        guard let network = error as? URLError else { return error.localizedDescription }
        switch network.code {
        case .timedOut: return "请求超时，请重试"
        case .networkConnectionLost: return "网络连接中断，请重试"
        default: return "无法连接图库，请检查网络后重试"
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "请检查图库地址"
        case .unavailable: "暂时无法连接图库"
        case .withdrawn: "作品已下架或暂不可用"
        case .invalidFile: "文件校验失败，请刷新后重试"
        case .unsupported: "此设备无法读取该格式"
        }
    }
}

/// 浏览和下载只使用公开接口。网络和媒体文件校验均在主线程外执行。
actor YunYuCatalogService {
    private let session: URLSession
    private let cache: YunYuDiskCache
    private let base: URL
    nonisolated let target: YunYuTarget
    /// 收藏按服务源隔离，忽略根地址结尾的斜杠。
    nonisolated let source: String

    /// 源切换后取消旧会话，包括尚在下载的文件和预取任务。
    nonisolated func cancelRequests() {
        session.invalidateAndCancel()
    }

    /// 只允许 HTTPS 或本机调试服务，阻止把后台地址、凭据或查询参数写入源地址。
    nonisolated static func endpoint(_ address: String) -> URL? {
        let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: value, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              host == "localhost" || host.contains(".") || host.contains(":"),
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/",
              let scheme = parts.scheme?.lowercased(),
              scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              (1...65535).contains(parts.port ?? 443), !value.trimmingCharacters(in: CharacterSet(charactersIn: "/")).hasSuffix(":")
        else { return nil }
        parts.scheme = scheme
        parts.host = host
        parts.path = ""
        if scheme == "https" && parts.port == 443 { parts.port = nil }
        return parts.url
    }

    /// 独立无 Cookie 会话，限制同一域名的并发连接，不共享管理后台登录状态。
    init(base: URL, target: YunYuTarget = .desktop, cache: YunYuDiskCache = .shared,
         configuration: URLSessionConfiguration = .ephemeral) {
        self.target = target
        self.cache = cache
        self.base = base
        source = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let config = configuration
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 20
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config)
    }

    /// 推荐页只请求一次公开聚合接口，不预取成品文件。
    func home(refresh: Bool = false, stale: Snapshot<YunYuHome>? = nil) async throws -> YunYuHome {
        try await read(path: "home", query: [], lifetime: 300, refresh: refresh, stale: stale)
    }

    /// 目录分页仅允许服务端定义的两种资源。
    enum Directory: String, Sendable { case categories, collections }

    /// 读取后续分类或专题，游标不在客户端拆解。
    func directory(_ kind: Directory, cursor: String? = nil, limit: Int = 24, refresh: Bool = false,
                   stale: Snapshot<YunYuDirectory>? = nil) async throws -> YunYuDirectory {
        try await read(path: kind.rawValue, query: pageQuery(cursor, limit), lifetime: 1800, refresh: refresh, stale: stale)
    }

    /// 专题详情返回服务端排序和当前设备的实际作品数量。
    func collection(id: String, cursor: String? = nil, limit: Int = 24, refresh: Bool = false,
                    stale: Snapshot<YunYuCollectionPage>? = nil) async throws -> YunYuCollectionPage {
        guard id.wholeMatch(of: /[a-z0-9-]{1,80}/) != nil else { throw YunYuError.withdrawn }
        let page: YunYuCollectionPage = try await read(path: "collections/" + id, query: pageQuery(cursor, limit),
                                                       lifetime: 300, refresh: refresh, stale: stale)
        guard page.collection.id == id else { throw YunYuError.withdrawn }
        return page
    }

    /// 分类、关键词和排序始终随游标一起发送。
    func list(cursor: String? = nil, limit: Int = 24, filter: YunYuFilter = .init(),
              refresh: Bool = false, stale: Snapshot<YunYuPage>? = nil) async throws -> YunYuPage {
        var query = pageQuery(cursor, limit)
        if !filter.term.isEmpty { query.append(URLQueryItem(name: "q", value: filter.term)) }
        if let category = filter.category { query.append(URLQueryItem(name: "category", value: category)) }
        if filter.order != .latest { query.append(URLQueryItem(name: "sort", value: filter.order.rawValue)) }
        return try await read(path: "wallpapers", query: query, lifetime: 300, refresh: refresh, stale: stale)
    }

    /// 所有公开列表使用相同的分页参数。
    private func pageQuery(_ cursor: String?, _ limit: Int) -> [URLQueryItem] {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        return query
    }

    /// 校验作品标识后读取详情，拒绝意外的作品或空的成品列表。
    func detail(id: String) async throws -> YunYuDetail {
        guard id.wholeMatch(of: /[a-z0-9-]{1,80}/) != nil else { throw YunYuError.withdrawn }
        let result: YunYuDetail = try await read(path: "wallpapers/" + id, query: [])
        guard result.id == id, result.assets.allSatisfy({ (1...65535).contains($0.width) && (1...65535).contains($0.height) }),
              !result.versions.isEmpty else { throw YunYuError.withdrawn }
        return result
    }

    /// 只保存静态预览地址。每次打开详情仍需请求最新的可见状态和分发规格。
    func detail(for work: YunYuWork) async throws -> YunYuDetail {
        let token = await cache.revision
        let result = try await detail(id: work.id)
        if let url = result.poster(for: work), (try? validateURL(url)) != nil {
            let key = posterKey(for: work)
            if await cache.read(key)?.data != url.dataRepresentation {
                await cache.store(url.dataRepresentation, for: key, revision: token)
            }
        }
        return result
    }

    /// 不同规格可能使用同一缩略图，桌面保留原有缓存键。
    private func posterKey(for work: YunYuWork) -> URL {
        let key = work.thumbnailUrl.appending(component: "yunyu-poster-url")
        return target == .desktop ? key : key.appending(component: target.rawValue)
    }

    /// 断网时仅回显已缓存的海报，不能用缓存推断作品仍然允许下载。
    func cachedPosterURL(for work: YunYuWork) async -> URL? {
        let key = posterKey(for: work)
        guard let hit = await cache.read(key),
              let url = URL(dataRepresentation: hit.data, relativeTo: nil),
              (try? validateURL(url)) != nil else { return nil }
        return url
    }

    /// 首页海报优先复用已核验过的静态预览地址。
    func posterURL(for work: YunYuWork) async throws -> URL? {
        if let url = await cachedPosterURL(for: work) { return url }
        return try await detail(for: work).poster(for: work)
    }

    /// 过期快照只用于提前渲染，随后仍等待本次视图任务内的网络刷新。
    typealias Snapshot<T> = @MainActor @Sendable (T) -> Void

    /// 未指定有效期的请求直接联网，真实详情永远不使用快照决定可否下载。
    private func read<T: Decodable & Sendable>(path: String, query: [URLQueryItem], lifetime: TimeInterval? = nil,
                                               refresh: Bool = false, stale: Snapshot<T>? = nil) async throws -> T {
        // URLSearchParams 会将未转义的加号解码成空格，关键词中的加号必须保留。
        var parts = URLComponents(url: base.appending(path: "api/v1/" + path), resolvingAgainstBaseURL: false)
        parts?.queryItems = [URLQueryItem(name: "target", value: target.rawValue)] + query
        let encoded = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = encoded
        guard let url = parts?.url else { throw YunYuError.invalidAddress }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let token = await cache.revision
        if let lifetime, !refresh, let hit = await cache.read(url),
           let snapshot = try? decoder.decode(T.self, from: hit.data) {
            try Task.checkCancellation()
            let age = Date().timeIntervalSince(hit.saved)
            if age >= 0 && age < lifetime { return snapshot }
            if let stale { await stale(snapshot) }
        }
        try Task.checkCancellation()
        let (data, response) = try await session.data(from: url)
        try Task.checkCancellation()
        try validate(response)
        let result = try decoder.decode(T.self, from: data)
        if lifetime != nil { await cache.store(data, for: url, revision: token) }
        return result
    }

    /// 下载和播放器共用资源地址检查，拒绝本地文件、明文外站及其他本机端口。
    func validateURL(_ url: URL) throws {
        guard let host = url.host, url.user == nil, url.password == nil,
              url.scheme == "https" || (base.scheme == "http" && url.scheme == "http" &&
                ["localhost", "127.0.0.1"].contains(host) && base.port == url.port) else {
            throw YunYuError.invalidAddress
        }
    }

    /// 只接受完整响应，区分作品下架与网络错误。
    private func validate(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, let url = http.url else { throw YunYuError.unavailable }
        try validateURL(url)
        if http.statusCode == 404 { throw YunYuError.withdrawn }
        guard http.statusCode == 200 else { throw YunYuError.unavailable }
    }

    /// 仅查磁盘，在弱网下无需等待网络超时就能回显上次看过的图片。
    func cachedArtwork(_ url: URL, pixels: Int) async throws -> CGImage? {
        try Task.checkCancellation()
        try validateURL(url)
        if let hit = await cache.read(url), let source = CGImageSourceCreateWithData(hit.data as CFData, nil),
           let image = try? sampled(source, pixels: pixels) {
            try Task.checkCancellation()
            return image
        }
        return nil
    }

    /// 缩略图预取禁用低数据模式和按流量计费的网络，用户主动打开的图片不受此限制。
    func artwork(_ url: URL, pixels: Int, prefetch: Bool = false) async throws -> CGImage {
        let token = await cache.revision
        if let image = try await cachedArtwork(url, pixels: pixels) { return image }
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        if prefetch {
            request.allowsConstrainedNetworkAccess = false
            request.allowsExpensiveNetworkAccess = false
            request.networkServiceType = .background
        }
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        try validate(response)
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { throw YunYuError.unsupported }
        let image = try sampled(source, pixels: pixels)
        if let bytes = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, bytes <= 8_000_000,
           let data = try? Data(contentsOf: file, options: .mappedIfSafe) {
            await cache.store(data, for: url, revision: token)
        }
        return image
    }

    /// 磁盘与网络来源使用相同的缩采样限制，只把压缩文件写入可清理目录。
    private func sampled(_ source: CGImageSource, pixels: Int) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw YunYuError.unsupported
        }
        return image
    }

    /// 仅用已验证的摘要与受支持的扩展名生成文件路径。
    private func destination(for asset: YunYuAsset, title: String, directory: URL) throws -> URL {
        guard let ext = asset.fileExtension, asset.sizeBytes > 0,
              asset.sha256.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw YunYuError.invalidFile }
        let folder = directory.appending(path: "YunYu/" + asset.sha256, directoryHint: .isDirectory)
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        if let existing = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
            options: .skipsHiddenFiles).first(where: { $0.pathExtension == ext }) {
            return existing
        }
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters))
            .joined(separator: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let name = String(cleaned.unicodeScalars.prefix(50))
        return folder.appending(component: (name.isEmpty ? "云屿壁纸" : name) + "." + ext)
    }

    /// 逐块校验文件，视频交给 AVFoundation 确认可播放后才允许入库。
    private func verify(_ file: URL, asset: YunYuAsset) async throws {
        let stream = try FileHandle(forReadingFrom: file)
        defer { try? stream.close() }
        var digest = SHA256()
        var count: Int64 = 0
        while let chunk = try stream.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            count += Int64(chunk.count)
            guard count <= asset.sizeBytes else { throw YunYuError.invalidFile }
            digest.update(data: chunk)
        }
        guard count == asset.sizeBytes, digest.finalize().map({ String(format: "%02x", $0) }).joined() == asset.sha256
        else { throw YunYuError.invalidFile }
        if asset.isVideo {
            let video = AVURLAsset(url: file)
            guard try await video.load(.isPlayable), try await !video.loadTracks(withMediaType: .video).isEmpty
            else { throw YunYuError.unsupported }
        } else {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 64, kCGImageSourceShouldCacheImmediately: true]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
            else { throw YunYuError.unsupported }
        }
    }

    /// 仅检查已登记的候选文件，缺失时允许重新下载，不写目录或修改已有文件。
    func isValidCopy(_ file: URL, asset: YunYuAsset) async throws -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        try await verify(file, asset: asset)
        return true
    }

    /// 已有同内容文件先复核后复用。新文件带正确扩展名暂存，取消和失败均清理暂存文件。
    func download(_ asset: YunYuAsset, title: String, directory: URL, workID: String? = nil,
                  progress: (@Sendable (Int) -> Void)? = nil) async throws -> URL {
        try Task.checkCancellation()
        let destination = try destination(for: asset, title: title, directory: directory)
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) {
            try await verify(destination, asset: asset)
            return destination
        }
        try validateURL(asset.url)
        let observer = progress.map { YunYuDownloadObserver(size: asset.sizeBytes, report: $0) }
        defer { observer?.stop() }
        let (file, response) = try await session.download(from: asset.url, delegate: observer)
        defer { try? manager.removeItem(at: file) }
        try Task.checkCancellation()
        // 用户停留在详情页时签名可能过期。仅刷新一次，不能把替换后的另一份文件当作原选择下载。
        if (response as? HTTPURLResponse)?.statusCode == 403, let workID,
           URLComponents(url: asset.url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "X-Amz-Signature" }) == true {
            observer?.stop()
            let current = try await detail(id: workID)
            guard let replacement = current.versions.first(where: { $0.id == asset.id && $0.sha256 == asset.sha256 &&
                $0.sizeBytes == asset.sizeBytes && $0.mimeType == asset.mimeType }) else { throw YunYuError.withdrawn }
            return try await download(replacement, title: title, directory: directory, progress: progress)
        }
        try validate(response)
        if let observer, let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            observer.update(bytes: Int64(bytes))
        }
        let staging = directory.appending(path: "." + UUID().uuidString + "." + destination.pathExtension)
        try manager.moveItem(at: file, to: staging)
        defer { try? manager.removeItem(at: staging) }
        try await verify(staging, asset: asset)
        try Task.checkCancellation()
        try manager.moveItem(at: staging, to: destination)
        return destination
    }
}

/// 异步下载接口自行处理临时文件，借助任务创建回调观察实际接收量，沿用系统任务取消机制。
nonisolated private final class YunYuDownloadObserver: NSObject, URLSessionTaskDelegate {
    private let size: Double
    private let report: @Sendable (Int) -> Void
    private let observation = Mutex<NSKeyValueObservation?>(nil)
    private let percent = Mutex(0)

    /// 使用清单大小，分块传输没有 Content-Length 时也能计算进度。
    init(size: Int64, report: @escaping @Sendable (Int) -> Void) {
        self.size = Double(size)
        self.report = report
    }

    /// 只监听当前成品任务，弱引用避免观察回调与任务互相持有。
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let token = task.observe(\.countOfBytesReceived, options: [.new]) { [weak self] task, _ in
            self?.update(bytes: task.countOfBytesReceived)
        }
        observation.withLock { $0 = token }
    }

    /// 仅在整数百分比前进时通知界面，完成传输后仍须独立校验文件。
    func update(bytes: Int64) {
        let value = Int(min(100, Double(bytes) * 100 / size))
        let advanced = percent.withLock { last in
            guard value > last else { return false }
            last = value
            return true
        }
        if advanced { report(value) }
    }

    /// 成功、失败和取消均解除观察，锁外注销以免与正在回调的线程互相等待。
    func stop() {
        let token = observation.withLock { current in
            defer { current = nil }
            return current
        }
        token?.invalidate()
    }
}
