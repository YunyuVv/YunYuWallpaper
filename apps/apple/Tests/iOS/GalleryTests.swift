import CryptoKit
import SwiftData
import XCTest
@testable import YunYuWallpaper

/// 核对目标设备、来源隔离以及显式选择规则。
@MainActor
final class GalleryTests: XCTestCase {
    /// 手动切换桌面应清理条件，回到本机时恢复手机或平板规格。
    func testTargetSwitch() {
        for target in [YunYuTarget.phone, .tablet] {
            let gallery = MobileGallery(target: target)
            XCTAssertEqual(gallery.service.target, target)
            gallery.browse(category: "landscape")
            let original = gallery.browser
            gallery.choose(gallery.desktop)
            XCTAssertEqual(gallery.service.target, .desktop)
            XCTAssertNil(gallery.browser.filter.category)
            XCTAssertFalse(original === gallery.browser)
            XCTAssertNotEqual(gallery.native.favoriteSource, gallery.desktop.favoriteSource)
            gallery.choose(gallery.native)
            XCTAssertEqual(gallery.service.target, target)
        }
    }

    /// 使用隔离内存容器验证同一作品的两个规格可独立收藏和移除。
    func testFavoritesAcrossTargets() throws {
        let container = try ModelContainer(for: YunYuFavorite.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let gallery = MobileGallery(target: .phone)
        let context = container.mainContext
        let work = YunYuWork(id: "sky", title: "天光", categoryName: "风景",
                             thumbnailUrl: URL(string: "https://fixture.invalid/thumb")!, hasImage: true, hasVideo: false)
        for source in [gallery.native, gallery.desktop] {
            gallery.toggle(work, via: source, context: context)
        }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<YunYuFavorite>()), 2)
        gallery.toggle(work, via: gallery.native, context: context)
        let persisted = try ModelContext(container).fetch(FetchDescriptor<YunYuFavorite>())
        XCTAssertEqual(persisted.map(\.source), [gallery.desktop.favoriteSource])
        XCTAssertFalse(gallery.favoriteError)
    }

    /// 离线接口按真实 target 返回不同数据，验证首页、搜索、翻页、专题和预览地址不串用。
    func testBrowsingWithDeviceSpecificCatalogs() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = YunYuDiskCache(root: directory)
        for target in [YunYuTarget.phone, .tablet, .desktop] {
            let api = service(target, cache: disk)
            let store = YunYuCatalogStore()
            await store.load(api)
            let work = try XCTUnwrap(store.homepage?.latest.items.first)
            XCTAssertEqual(work.title, target.rawValue)
            let before = await api.cachedPosterURL(for: work)
            XCTAssertNil(before)
            let detail = try await api.detail(for: work)
            let cached = await api.cachedPosterURL(for: work)
            XCTAssertEqual(cached?.lastPathComponent, target.rawValue + ".jpg")
            XCTAssertEqual(detail.versions.map(\.role), ["image"])
            store.show(.library)
            store.selectCategory("sky")
            store.search("A+B")
            store.sort(.oldest)
            await store.load(api)
            XCTAssertEqual(store.items.map(\.id), ["sky"])
            XCTAssertTrue(store.canLoadMore)
            store.more()
            await store.load(api)
            XCTAssertEqual(store.items.map(\.id), ["sky", "sea"])
            XCTAssertFalse(store.canLoadMore)
            let topic = try XCTUnwrap(store.homepage?.collections.items.first)
            store.show(.collections, topic: topic)
            await store.load(api)
            XCTAssertEqual(store.items.first?.title, target.rawValue)
            XCTAssertNil(store.failure)
        }
    }

    /// 模拟过期签名，必须用相同目标下重新核验的版本重试，随后拒绝错误摘要。
    func testDownloadRefreshAndIntegrity() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let api = service(.tablet, cache: YunYuDiskCache(root: directory.appending(path: "cache")))
        let detail = try await api.detail(id: "sky")
        let asset = try XCTUnwrap(detail.versions.first)
        let expired = YunYuAsset(role: asset.role, variant: asset.variant,
            url: URL(string: "https://fixture.invalid/expired?X-Amz-Signature=test")!,
            mimeType: asset.mimeType, width: asset.width, height: asset.height, sizeBytes: asset.sizeBytes,
            sha256: asset.sha256, durationMs: nil, frameRate: nil)
        let url = try await api.download(expired, title: "试图", directory: directory, workID: "sky")
        XCTAssertEqual(try Data(contentsOf: url), CatalogFixture.photo)
        let damaged = try await api.detail(id: "damaged")
        do {
            _ = try await api.download(XCTUnwrap(damaged.versions.first), title: "校验", directory: directory)
            XCTFail("不应保存内容摘要不匹配的文件")
        } catch YunYuError.invalidFile {}
    }

    /// 分享同一作品时即使成品地址已无法访问，也应复用已校验的本地文件。最后一个持有者释放后清理。
    func testShareReusesVerifiedFile() async throws {
        let directory = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: directory) }
        let api = service(.tablet, cache: YunYuDiskCache(root: directory))
        let page = try await api.home()
        let work = try XCTUnwrap(page.latest.items.first)
        let detail = try await api.detail(for: work)
        let asset = try XCTUnwrap(detail.versions.first)
        let unavailable = YunYuAsset(role: asset.role, variant: asset.variant,
            url: URL(string: "https://fixture.invalid/expired")!, mimeType: asset.mimeType,
            width: asset.width, height: asset.height, sizeBytes: asset.sizeBytes,
            sha256: asset.sha256, durationMs: nil, frameRate: nil)
        var shared: ExportedFile?
        do {
            let transfer = WallpaperDownload()
            transfer.start(.share, asset: asset, work: work, service: api)
            await transfer.task?.value
            let original = try XCTUnwrap(transfer.exported?.url)
            transfer.exported = nil
            transfer.start(.share, asset: unavailable, work: work, service: api)
            await transfer.task?.value
            XCTAssertNil(transfer.failure)
            shared = transfer.exported
            XCTAssertEqual(shared?.url, original)
        }
        let url = try XCTUnwrap(shared?.url)
        XCTAssertEqual(try Data(contentsOf: url), CatalogFixture.photo)
        shared = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    /// 每项检查拥有独立缓存，避免复用调试应用的正式数据。
    private func temporaryRoot() -> URL {
        URL.temporaryDirectory.appending(path: UUID().uuidString)
    }

    /// 只在测试进程拦截请求，无需服务器、相册权限或管理凭据。
    private func service(_ target: YunYuTarget, cache: YunYuDiskCache) -> YunYuCatalogService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogFixture.self]
        return YunYuCatalogService(base: URL(string: "https://fixture.invalid")!, target: target,
                                   cache: cache, configuration: config)
    }
}

/// 测试专用公开接口。不同规格故意共享缩略图 URL，以检验海报缓存键和游标。
private final class CatalogFixture: URLProtocol, @unchecked Sendable {
    static let photo = try! Data(contentsOf: Bundle.main.url(forResource: "hills", withExtension: "jpg")!)

    /// 仅处理约定的离线主机。
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "fixture.invalid" }

    /// 保留编码后的搜索词和所有参数。
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// 同步返回有限的固定响应，不启动外部服务。
    override func startLoading() {
        guard let url = request.url else { return }
        let (code, bytes) = Self.response(for: url)
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: bytes)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// 同步响应没有需要取消的后台任务。
    override func stopLoading() {}

    /// 返回贴合契约的数据。错误的设备、过滤条件或分页参数一律失败。
    private static func response(for url: URL) -> (Int, Data) {
        if url.path == "/expired" { return (403, Data()) }
        if url.path == "/tablet-original" { return (200, photo) }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let args = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
        guard let target = args["target"], YunYuTarget(rawValue: target) != nil else { return (400, Data()) }
        let work = #"{"id":"sky","title":"\#(target)","category_name":"风景","thumbnail_url":"https://fixture.invalid/thumb","has_image":true,"has_video":false}"#
        let group = #"{"id":"sky","name":"风景","count":2,"cover_url":"https://fixture.invalid/thumb"}"#
        let result: String
        switch url.path {
        case "/api/v1/home":
            result = #"{"featured":[],"latest":{"items":[\#(work)]},"categories":{"items":[\#(group)]},"collections":{"items":[\#(group)]}}"#
        case "/api/v1/wallpapers":
            guard args["category"] == "sky", args["q"] == "A+B", args["sort"] == "oldest",
                  url.absoluteString.contains("A%2BB") else { return (400, Data()) }
            if args["cursor"] == target {
                let sea = work.replacingOccurrences(of: "sky", with: "sea")
                result = #"{"items":[\#(work),\#(sea)]}"#
            } else {
                result = #"{"items":[\#(work)],"next_cursor":"\#(target)"}"#
            }
        case "/api/v1/collections/sky":
            result = #"{"collection":\#(group),"items":[\#(work)]}"#
        case "/api/v1/wallpapers/sky", "/api/v1/wallpapers/damaged":
            let slug = url.lastPathComponent
            let digest = slug == "sky" ? SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined() : String(repeating: "0", count: 64)
            let fields = #""variant":"hd","width":1920,"height":1080,"mime_type":"image/jpeg","size_bytes":\#(photo.count),"sha256":"\#(digest)""#
            result = #"{"id":"\#(slug)","title":"风景","assets":[{"role":"preview","url":"https://fixture.invalid/\#(target).jpg",\#(fields)},{"role":"image","url":"https://fixture.invalid/\#(target)-original",\#(fields)}]}"#
        default: return (404, Data())
        }
        return (200, Data(result.utf8))
    }
}
