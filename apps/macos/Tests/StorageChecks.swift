import Foundation
@testable import wallpaper

/// 仅在脚本创建的临时目录内构造应用包、数据库、素材和缓存，隔离正式网络缓存。
enum StorageChecks {
    /// 校验空目录、旧库隔离、受保护文件、两种独立清理及符号链接边界。
    static func run(root: URL, preview: (StorageService) async throws -> Void) async throws {
        let base = root.appending(path: "StorageChecks")
        let manager = FileManager.default
        let cache = URLCache(memoryCapacity: 1024 * 1024, diskCapacity: 0, diskPath: nil)
        let database = "Application Support/YunYuWallpaper"
        let paths = AppDataPaths(library: base, identifier: "test")
        let service = StorageService(store: base.appending(path: database + "/default.store"),
            paths: paths, application: base.appending(path: "Demo.app"), network: cache,
            catalog: YunYuDiskCache(root: base.appending(path: "Caches/test/YunYuCatalog")))
        let empty = try await service.scan()
        precondition(empty.total == 0 && !empty.incomplete && !manager.fileExists(atPath: base.path))
        try await service.clean(.cache)
        try await service.clean(.oldLogs)
        // 直接注入响应，不发起网络请求，也不访问 URLCache.shared。
        let url = URL(string: "https://example.invalid/storage-test")!
        let request = URLRequest(url: url)
        let response = URLResponse(url: url, mimeType: "image/jpeg", expectedContentLength: 3, textEncodingName: nil)
        cache.storeCachedResponse(CachedURLResponse(response: response, data: Data([1, 2, 3]),
                                                   storagePolicy: .allowedInMemoryOnly), for: request)
        precondition(cache.cachedResponse(for: request) != nil)

        /// 记录文件系统实际分配量，避免把逻辑字节数误作磁盘占用。
        func write(_ name: String, _ blocks: Int = 1) throws -> Int64 {
            let url = base.appending(path: name)
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 71, count: blocks * 4096).write(to: url)
            return Int64(try url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize!)
        }

        // 模拟另一个应用的默认库和旧客户端文件，新版既不统计也不清理这些路径。
        let excluded = ["Application Support/default.store", "Application Support/wallpaper/MediaLibrary/旧版.png",
                        "Application Support/wallpaper/Logs/wallpaper-2020-01-01.log",
                        "Containers/test/Data/Library/Application Support/default.store"]
        for name in excluded { _ = try write(name) }
        let store = try paths.prepareStore()
        precondition(store.path == base.appending(path: database + "/default.store").path)
        precondition(paths.catalog.path == base.appending(path: "Caches/test/YunYuCatalog").path)
        let logs = database + "/Logs/"
        let library = database + "/MediaLibrary/"
        let previews = "Caches/test/SeasonalPreview/"
        let image = String(repeating: "a", count: 64) + ".jpg"
        let day = DateFormatter()
        day.dateFormat = "yyyy-MM-dd"
        let today = logs + "wallpaper-" + day.string(from: Date()) + ".log"
        let history = logs + "wallpaper-2020-01-01.log"
        let media = try write(library + "YunYu/asset/原图.jpg", 760) + write(library + "视频.mp4", 600)
        let application = try write("Demo.app/Contents/MacOS/Demo", 680)
        let data = try write(database + "/default.store", 120) + write(database + "/default.store-shm")
            + write(database + "/default.store-wal") + write(today) + write(logs + "保留.log")
            + write("Caches/test/SeasonalDesktop/" + image, 240) + write(previews + "保留.jpg")
            + write("Preferences/test.plist") + write(database + "/seasonal-desktop-state.json")
            + write(logs + "wallpaper-2000-99-99.log")
        let oldLogs = try write(history, 36)
        let removable = try write(previews + "landscape.png", 60) + write(previews + image, 160)
        let outside = base.appending(path: "External/landscape.png")
        _ = try write("External/landscape.png", 8)
        for link in [library + "外部文件", previews + String(repeating: "b", count: 64) + ".jpg"] {
            try manager.createSymbolicLink(at: base.appending(path: link), withDestinationURL: outside)
        }
        let usage = try await service.scan()
        precondition(!usage.incomplete && usage.application == application && usage.media == media)
        precondition(usage.data == data && usage.oldLogs == oldLogs && usage.cache == removable)
        precondition(usage.total == application + media + data + oldLogs + removable)
        try await preview(service)

        try await service.clean(.cache)
        let afterCache = try await service.scan()
        precondition(cache.cachedResponse(for: request) == nil)
        precondition(afterCache.cache == 0 && afterCache.total == usage.total - removable)
        precondition(manager.fileExists(atPath: base.appending(path: history).path))
        try await service.clean(.oldLogs)
        let afterLogs = try await service.scan()
        precondition(afterLogs.oldLogs == 0 && afterLogs.total == application + media + data)
        precondition(manager.fileExists(atPath: base.appending(path: today).path))
        precondition(!manager.fileExists(atPath: base.appending(path: history).path))
        try await service.clean(.cache)
        try await service.clean(.oldLogs)

        for name in excluded {
            let data = try Data(contentsOf: base.appending(path: name))
            precondition(data == Data(repeating: 71, count: 4096))
        }
        let folder = base.appending(path: "Caches/test/SeasonalPreview")
        try manager.moveItem(at: folder, to: base.appending(path: "Saved"))
        try manager.createSymbolicLink(at: folder, withDestinationURL: outside.deletingLastPathComponent())
        do {
            try await service.clean(.cache)
            preconditionFailure("不能清理符号链接所指向的目录")
        } catch CocoaError.fileReadNoPermission {}
        precondition(manager.fileExists(atPath: outside.path))
        print("磁盘分组、缓存与历史日志清理、旧库及外部文件保护检查通过")
    }
}
