import Darwin
import Foundation

/// 按实际文件分组估算磁盘占用，内存缩略图不参与求和。
nonisolated struct StorageUsage: Sendable {
    var media: Int64 = 0
    var application: Int64 = 0
    var data: Int64 = 0
    var cache: Int64 = 0
    var oldLogs: Int64 = 0
    var incomplete = false

    var total: Int64 { media + application + data + cache + oldLogs }
}

/// 只允许清理可再生成的预览、网络响应和已结束日期的日志。
nonisolated enum StorageCleanup: Sendable {
    case cache, oldLogs
}

/// 文件遍历和清理在独立 actor 上串行执行，不接收模型、书签或用户选择的外部文件。
actor StorageService {
    private let paths: AppDataPaths
    private let application: URL
    private let store: URL?
    private let network: URLCache
    private let catalog: YunYuDiskCache

    /// 使用当前容器的数据库地址，独立检查可注入完整的临时目录和隔离缓存。
    init(store: URL?, paths: AppDataPaths = .current, application: URL = Bundle.main.bundleURL,
         network: URLCache = .shared,
         catalog: YunYuDiskCache = .shared) {
        self.catalog = catalog
        self.store = store
        self.paths = paths
        self.application = application
        self.network = network
    }

    /// 只统计已知位置。桌面合成图可能仍被断开的屏幕引用，始终归入受保护数据。
    func scan() async throws -> StorageUsage {
        var result = StorageUsage()
        result.application = try size(application, incomplete: &result.incomplete)
        result.media = try size(paths.media, incomplete: &result.incomplete)
        if let store {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                result.data += try size(URL(filePath: store.path + suffix), incomplete: &result.incomplete)
            }
        }
        for file in [paths.preferences, paths.desktopState, paths.desktop] {
            result.data += try size(file, incomplete: &result.incomplete)
        }
        result.cache = Int64(network.currentDiskUsage)
        do { result.cache += try await catalog.usage() }
        catch { result.incomplete = true }
        for kind in [StorageCleanup.cache, .oldLogs] {
            do {
                try visit(kind) { _, bytes, removable in
                    if !removable { result.data += bytes }
                    else if kind == .cache { result.cache += bytes }
                    else { result.oldLogs += bytes }
                }
            } catch is CancellationError { throw CancellationError() }
            catch { result.incomplete = true }
        }
        return result
    }

    /// 固定目录描述符并禁止沿符号链接打开，逐项解除普通文件链接，绝不递归删除目录。
    func clean(_ kind: StorageCleanup) async throws {
        try Task.checkCancellation()
        if kind == .cache {
            try await catalog.clear()
            network.removeAllCachedResponses()
        }
        let directory = location(kind)
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard descriptor >= 0 else {
            if errno == ENOENT { return }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { close(descriptor) }
        try visit(kind) { name, _, removable in
            guard removable else { return }
            if unlinkat(descriptor, name, 0) != 0 && errno != ENOENT {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
    }

    /// 清理路径固定到两个专用目录，不接受界面传入的任意路径。
    private func location(_ kind: StorageCleanup) -> URL {
        kind == .cache ? paths.preview : paths.logs
    }

    /// 统计与清理共用文件名规则。只处理合成器产物和按天生成的日志，保留当天日志。
    private func visit(_ kind: StorageCleanup, body: (String, Int64, Bool) throws -> Void) throws {
        let directory = location(kind)
        guard try attributes(directory)?.isDirectory == true else { return }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let today = Calendar.current.startOfDay(for: Date())
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for file in files {
            try Task.checkCancellation()
            guard let info = try attributes(file), info.isRegularFile == true else { continue }
            let name = file.lastPathComponent
            let removable: Bool
            switch kind {
            case .cache:
                removable = name == "landscape.png" || name.wholeMatch(of: /[0-9a-f]{64}\.jpg/) != nil
            case .oldLogs:
                if let match = name.wholeMatch(of: /wallpaper-([0-9]{4}-[0-9]{2}-[0-9]{2})\.log/),
                   let day = formatter.date(from: String(match.1)) {
                    removable = day < today
                } else {
                    removable = false
                }
            }
            try body(name, bytes(info), removable)
        }
    }

    /// 目录不存在是正常空状态，权限失败则标记统计不完整。跳过符号链接及其指向的文件。
    private func attributes(_ url: URL) throws -> URLResourceValues? {
        do {
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey,
                                                        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey])
            return info.isSymbolicLink == true ? nil : info
        } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    /// 优先按磁盘分配量计算，文件系统未提供时回退到文件长度。
    private func bytes(_ info: URLResourceValues) -> Int64 {
        Int64(info.totalFileAllocatedSize ?? info.fileAllocatedSize ?? info.fileSize ?? 0)
    }

    /// 逐层统计应用包与嵌套素材，单个文件不可读时仍展示其他文件的占用。
    private func size(_ url: URL, incomplete: inout Bool) throws -> Int64 {
        try Task.checkCancellation()
        do {
            guard let info = try attributes(url) else { return 0 }
            if info.isRegularFile == true { return bytes(info) }
            guard info.isDirectory == true else { return 0 }
            var total: Int64 = 0
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) {
                total += try size(child, incomplete: &incomplete)
            }
            return total
        } catch is CancellationError { throw CancellationError() }
        catch {
            incomplete = true
            return 0
        }
    }
}
