import Foundation
import SwiftData
import SwiftUI
@testable import wallpaper

/// 在临时目录中模拟旧库升级、重开和缓存管理，不接触正式用户数据。
enum YunYuFavoriteChecks {
    /// 从没有在线收藏表的旧结构建立一条本地收藏。
    private static func makeLegacyStore(_ url: URL) throws {
        let schema = Schema([MediaItem.self, Album.self, Rule.self, ScreenProfile.self, History.self])
        let old = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        old.mainContext.insert(MediaItem(type: .image, fileURL: url.deletingLastPathComponent().appending(path: "local.jpg"),
                                         isFavorite: true))
        try old.mainContext.save()
    }

    /// 从原路径打开现有库，让 SwiftData 执行新增模型的轻量迁移。
    private static func migratedStore(_ url: URL) throws -> ModelContainer {
        let schema = Schema([MediaItem.self, YunYuFavorite.self, Album.self, Rule.self, ScreenProfile.self, History.self])
        return try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
    }

    /// 同一作品标识在不同来源下互相独立，取消在线收藏不影响本地素材。
    static func persistence(root: URL) throws {
        let paths = AppDataPaths(library: root.appending(path: "IsolatedLibrary"), identifier: "test")
        let url = try paths.prepareStore()
        try makeLegacyStore(url)
        try checkFreshInstall(root: root)
        let work = YunYuWork(id: "test", title: "山谷", categoryName: "风景", thumbnailUrl: url, hasImage: true, hasVideo: false)
        do {
            let store = try migratedStore(url)
            for source in ["one", "two"] {
                try YunYuFavorite.toggle(work, source: source, context: store.mainContext)
            }
        }
        let reopened = try migratedStore(url)
        let context = reopened.mainContext
        let saved = try context.fetch(FetchDescriptor<YunYuFavorite>())
        precondition(saved.count == 2 && saved.allSatisfy { $0.matches("风景", type: .image) && !$0.matches("", type: .video) })
        try YunYuFavorite.toggle(work, source: "two", context: context)
        let remaining = try context.fetch(FetchDescriptor<YunYuFavorite>())
        let local = try context.fetch(FetchDescriptor<MediaItem>())
        precondition(remaining.map(\.source) == ["one"] && local.count == 1 && local[0].isFavorite)
        print("旧库新增在线收藏、持久化、跨来源隔离与本地收藏保护通过")
    }

    /// 同一目录已有旧客户端的默认库时，新标识首次启动应为空，再次启动只打开自己的库。
    private static func checkFreshInstall(root: URL) throws {
        let library = root.appending(path: "FreshLibrary")
        let shared = library.appending(path: "Application Support/default.store")
        try FileManager.default.createDirectory(at: shared.deletingLastPathComponent(), withIntermediateDirectories: true)
        try makeLegacyStore(shared)
        let paths = AppDataPaths(library: library, identifier: "com.biliww.yunyuwallpaper")
        let url = try paths.prepareStore()
        precondition(url.path == library.appending(path: "Application Support/YunYuWallpaper/default.store").path)
        do {
            let store = try migratedStore(url)
            let count = try store.mainContext.fetchCount(FetchDescriptor<MediaItem>())
            precondition(count == 0)
            store.mainContext.insert(MediaItem(type: .image, fileURL: paths.media.appending(path: "new.jpg")))
            try store.mainContext.save()
        }
        let reopened = try migratedStore(paths.prepareStore())
        let items = try reopened.mainContext.fetch(FetchDescriptor<MediaItem>())
        precondition(items.count == 1 && items.first?.fileURL.lastPathComponent == "new.jpg")
        let previous = try migratedStore(shared)
        let old = try previous.mainContext.fetch(FetchDescriptor<MediaItem>())
        precondition(old.count == 1 && old.first?.fileURL.lastPathComponent == "local.jpg")
        print("新旧数据库隔离、空库首次启动及重开通过")
    }

    /// 小容量下验证访问顺序、磁盘重开、清理序号和符号链接保护。
    static func disk(root: URL) async throws {
        let folder = root.appending(path: "disk")
        let cache = YunYuDiskCache(root: folder, limit: 90_000)
        let urls = (1...3).map { URL(string: "https://example.invalid/list?page=\($0)")! }
        let bytes = Data(repeating: 126, count: 36_000)
        let token = await cache.revision
        await cache.store(bytes, for: urls[0], revision: token)
        await cache.store(bytes, for: urls[1], revision: token)
        let first = await cache.read(urls[0])
        precondition(first?.data == bytes)
        await cache.store(bytes, for: urls[2], revision: token)
        let evicted = await cache.read(urls[1])
        let reopened = YunYuDiskCache(root: folder)
        let retained = await reopened.read(urls[0])
        precondition(evicted == nil && retained?.data == bytes)
        let manager = FileManager.default
        let keep = folder.appending(path: "保留.txt")
        try bytes.write(to: keep)
        let link = folder.appending(path: String(repeating: "a", count: 64) + ".yy")
        try manager.createSymbolicLink(at: link, withDestinationURL: keep)
        let storage = StorageService(store: nil, paths: AppDataPaths(library: root.appending(path: "isolation")), application: keep,
                                     network: URLCache(memoryCapacity: 0, diskCapacity: 0, diskPath: nil), catalog: cache)
        let before = try await storage.scan()
        precondition(before.cache > 0 && before.cache <= 90_000)
        try await storage.clean(.cache)
        await cache.store(bytes, for: urls[0], revision: token)
        let after = try await storage.scan()
        precondition(after.cache == 0 && manager.fileExists(atPath: link.path) && manager.fileExists(atPath: keep.path))
        print("图库磁盘缓存重开、容量、最近访问淘汰、统计与清理隔离通过")
    }

    /// 构造可辨识的旧首页，检查有效时直读、强制刷新和超时先展示再联网。
    static func freshness(base: URL, root: URL) async throws {
        let folder = root.appending(path: "freshness")
        let disk = YunYuDiskCache(root: folder)
        let service = YunYuCatalogService(base: base, cache: disk)
        let url = base.appending(path: "api/v1/home").appending(queryItems: [URLQueryItem(name: "target", value: "desktop")])
        let empty = Data("""
        {"featured":[],"latest":{"items":[],"next_cursor":"test"},"categories":{"items":[]},"collections":{"items":[]}}
        """.utf8)
        let token = await disk.revision
        await disk.store(empty, for: url, revision: token)
        let cached = try await service.home()
        precondition(cached.latest.nextCursor == "test")
        let fresh = try await service.home(refresh: true)
        precondition(fresh.latest.nextCursor != "test")
        await disk.store(empty, for: url, revision: token)
        let file = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first!
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: Data(repeating: 0, count: 8))
        try handle.close()
        var stale = false
        let updated = try await service.home { page in stale = page.latest.nextCursor == "test" }
        precondition(stale && updated.latest.nextCursor != "test")
        print("首页命中、强制刷新、过期回显和联网更新通过")

        // 只在隔离缓存中放入图片，地址没有对应网络文件，确保重开后直接命中磁盘。
        let imageURL = base.appending(path: "unavailable-preview.png")
        let source = try Data(contentsOf: root.appending(path: "日暮群山.png"))
        await disk.store(source, for: imageURL, revision: token)
        let reopened = YunYuCatalogService(base: base, cache: YunYuDiskCache(root: folder))
        let thumb = try await reopened.artwork(imageURL, pixels: 640)
        let preview = try await reopened.artwork(imageURL, pixels: 1600)
        precondition(thumb.width == 640 && preview.width == 1280)
        print("磁盘预览重开、缩略图与大图采样通过")
    }

    /// 真实作品加入临时收藏，保存混合画廊和窄窗搜索结果。
    static func gallery(work: YunYuWork, service: YunYuCatalogService, snapshots: GallerySnapshots) async throws {
        let context = snapshots.container.mainContext
        let before = try context.fetchCount(FetchDescriptor<MediaItem>())
        try YunYuFavorite.toggle(work, source: service.source, context: context)
        let after = try context.fetchCount(FetchDescriptor<MediaItem>())
        precondition(before == after)
        // 作品下架后查看详情仍要联网，不能误删收藏或生成本地素材。
        let withdrawn = YunYuWork(id: UUID().uuidString.lowercased(), title: "暂不可用", categoryName: work.categoryName,
                                  thumbnailUrl: work.thumbnailUrl, hasImage: true, hasVideo: false)
        try YunYuFavorite.toggle(withdrawn, source: service.source, context: context)
        do {
            _ = try await service.detail(id: withdrawn.id)
            preconditionFailure("已下架作品不能使用缓存详情")
        } catch YunYuError.withdrawn {}
        let saved = try context.fetch(FetchDescriptor<YunYuFavorite>())
        precondition(saved.contains { $0.slug == withdrawn.id })
        try YunYuFavorite.toggle(withdrawn, source: service.source, context: context)
        print("在线收藏无需下载、下架保留及取消收藏通过")

        /// 在两种布局下使用独立的搜索绑定。
        func view(_ keyword: String) -> LibraryView {
            LibraryView(selectionIDs: .constant([]), focusedItemID: .constant(nil), searchText: .constant(keyword),
                        category: .constant(.all), showFavoritesOnly: .constant(false), favoritesPage: true, yunYuService: service,
                        onImport: {}, onApply: { _ in }, onShowDetail: { _ in })
        }
        try await snapshots.save(view(""), name: "yunyu-favorites", width: 920, height: 590, dark: false)
        try await snapshots.save(view(work.title), name: "yunyu-favorites-small", width: 460, height: 440, dark: true)
    }
}
