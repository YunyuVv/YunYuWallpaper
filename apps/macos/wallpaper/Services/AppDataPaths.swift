import Foundation

/// 云屿壁纸只管理自己的数据目录。路径计算不创建文件，测试可注入独立的 Library。
nonisolated struct AppDataPaths: Sendable {
    static let current = AppDataPaths(library: .libraryDirectory)
    private let library: URL
    private let identifier: String

    /// 系统偏好和缓存使用应用标识，持久化目录使用稳定的产品名，不随显示语言变化。
    init(library: URL, identifier: String = Bundle.main.bundleIdentifier ?? "YunYuWallpaper") {
        self.library = library
        self.identifier = identifier
    }

    var support: URL { library.appending(path: "Application Support/YunYuWallpaper", directoryHint: .isDirectory) }
    var media: URL { support.appending(path: "MediaLibrary", directoryHint: .isDirectory) }
    var logs: URL { support.appending(path: "Logs", directoryHint: .isDirectory) }
    var desktopState: URL { support.appending(path: "seasonal-desktop-state.json") }
    var preferences: URL { library.appending(path: "Preferences/\(identifier).plist") }
    private var cache: URL { library.appending(path: "Caches/\(identifier)", directoryHint: .isDirectory) }
    var desktop: URL { cache.appending(path: "SeasonalDesktop", directoryHint: .isDirectory) }
    var preview: URL { cache.appending(path: "SeasonalPreview", directoryHint: .isDirectory) }
    var catalog: URL { cache.appending(path: "YunYuCatalog", directoryHint: .isDirectory) }

    /// 首次启动先建父目录。失败时上报错误，避免回退使用其他应用的 default.store。
    func prepareStore() throws -> URL {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appending(path: "default.store")
    }
}
