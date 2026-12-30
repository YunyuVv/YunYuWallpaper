import CryptoKit
import Darwin
import Foundation
import OSLog

/// 只缓存公开元数据和压缩预览。文件名不含搜索词或地址，原图、收藏和用户素材不经过这里。
actor YunYuDiskCache {
    #if os(macOS)
    static let shared = YunYuDiskCache(root: AppDataPaths.current.catalog)
    #else
    static let shared = YunYuDiskCache(root: URL.cachesDirectory.appending(path: "YunYuCatalog", directoryHint: .isDirectory))
    #endif

    /// 时间戳用于判断是否需要刷新，与最近访问时间分开记录。
    struct Hit: Sendable {
        let data: Data
        let saved: Date
    }

    /// 序号随清理递增，旧请求晚到时不得重新填满已清空的磁盘。
    private(set) var revision = 0
    private let root: URL
    private let limit: Int
    private let manager = FileManager.default
    private var indexed = false
    private var loggedFailure = false
    private var entries: [String: (bytes: Int, used: Date)] = [:]
    private var total = 0

    /// 测试使用隔离目录和小配额，生产按文件分配量限制在 200 MB。
    init(root: URL, limit: Int = 200_000_000) {
        self.root = root
        self.limit = limit
    }

    /// 完整 URL 包含服务源、设备、查询条件及游标。内容更新后的图片有独立地址。
    private func name(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() + ".yy"
    }

    /// 首次访问或统计时重建索引，不跟随目录或文件符号链接。
    private func index() throws {
        guard !indexed else { return }
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { entries = [:]; total = 0; indexed = true; return }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { close(fd) }
        let urls = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        entries = [:]
        total = 0
        for url in urls {
            let key = url.lastPathComponent
            guard key.wholeMatch(of: /[a-f0-9]{64}\.yy/) != nil else { continue }
            var info = stat()
            guard fstatat(fd, key, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { continue }
            let bytes = max(Int(info.st_size), Int(info.st_blocks) * 512)
            entries[key] = (bytes, Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)))
            total += bytes
        }
        indexed = true
    }

    /// 命中时只更新访问顺序，不延长数据的有效期。损坏、过大或缺失的文件按未命中处理。
    func read(_ url: URL) -> Hit? {
        let key = name(url)
        do { try index() } catch { return nil }
        guard let entry = entries[key], entry.bytes <= limit else { return nil }
        let file = root.appending(component: key)
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: entry.bytes), data.count > 8 else { return nil }
        let seconds = data.withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        let now = Date()
        entries[key]?.used = now
        if now.timeIntervalSince(entry.used) >= 30 { futimes(fd, nil) }
        return Hit(data: Data(data.dropFirst(8)), saved: Date(timeIntervalSince1970: Double(seconds)))
    }

    /// 写入前检查清理序号，原子替换单个文件。不能写缓存时仍允许正常浏览。
    func store(_ data: Data, for url: URL, revision token: Int) async {
        guard revision == token, !Task.isCancelled, !data.isEmpty, data.count + 8 <= limit else { return }
        do {
            try index()
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard fd >= 0 else { return }
            defer { close(fd) }
            let key = name(url)
            let file = root.appending(component: key)
            let now = Date()
            var payload = withUnsafeBytes(of: UInt64(now.timeIntervalSince1970).bigEndian) { Data($0) }
            payload.append(data)
            try payload.write(to: file, options: .atomic)
            var info = stat()
            guard fstatat(fd, key, &info, AT_SYMLINK_NOFOLLOW) == 0 else { indexed = false; return }
            let bytes = max(payload.count, Int(info.st_blocks) * 512)
            total += bytes - (entries[key]?.bytes ?? 0)
            entries[key] = (bytes, now)
            if total > limit {
                for victim in entries.sorted(by: { $0.value.used < $1.value.used }) {
                    try remove(victim.key, fd: fd)
                    if total <= limit { break }
                }
            }
        } catch {
            indexed = false
            if !loggedFailure {
                loggedFailure = true
                await catalogWarning("写入浏览缓存失败")
            }
        }
    }

    /// 统计时重新核对文件系统，因为系统本身也可以回收 Caches 中的文件。
    func usage() throws -> Int64 {
        indexed = false
        try index()
        return Int64(total)
    }

    /// 只清理专属目录中可识别的文件，不递归删除目录或外部文件。
    func clear() throws {
        revision += 1
        indexed = false
        try index()
        guard !entries.isEmpty else { return }
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        for key in Array(entries.keys) {
            try Task.checkCancellation()
            try remove(key, fd: fd)
        }
    }

    /// 清理与淘汰走同一路径，即使文件已由系统移除也同步扣减索引。
    private func remove(_ key: String, fd: Int32) throws {
        guard unlinkat(fd, key, 0) == 0 || errno == ENOENT else { throw CocoaError(.fileWriteNoPermission) }
        total -= entries.removeValue(forKey: key)?.bytes ?? 0
    }
}

/// 只记录固定错误描述，避免将带签名的下载地址写入日志。
@MainActor
func catalogWarning(_ message: String) {
    #if os(macOS)
    LogCenter.log("[云屿图库] " + message, level: .warning)
    #else
    Logger(subsystem: Bundle.main.bundleIdentifier ?? "YunYu", category: "Catalog").warning("\(message)")
    #endif
}
