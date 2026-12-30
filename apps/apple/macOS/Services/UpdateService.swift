import AppKit // NSWorkspace
import Foundation // URLSession
import Synchronization // 保护下载回调共享的进度状态

// UpdateService：检查远端 JSON 更新信息
enum UpdateService {
    struct UpdatePayload: Decodable {
        let latest: UpdateRelease
        let minimum: UpdateMinimum?
    }

    struct UpdateRelease: Decodable {
        let version: String
        let build: Int
        let title: String
        let notes: String
        let pubDate: String
        let downloadURL: URL
        let sizeBytes: Int?
        let sha256: String?

        private enum CodingKeys: String, CodingKey {
            case version
            case build
            case title
            case notes
            case pubDate = "pub_date"
            case downloadURL = "download_url"
            case sizeBytes = "size_bytes"
            case sha256
        }
    }

    struct UpdateMinimum: Decodable {
        let version: String
        let build: Int
    }

    enum CheckResult {
        case upToDate
        case updateAvailable(release: UpdateRelease, isMandatory: Bool)
    }

    enum DownloadResult {
        case success(fileURL: URL)
        case failure(Error)
    }

    static func checkUpdates(from feedURL: URL) async throws -> CheckResult {
        LogCenter.log("[更新] 开始请求更新 JSON：\(feedURL.absoluteString)")
        let (data, response) = try await URLSession.shared.data(from: feedURL)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            LogCenter.log("[更新] 请求更新 JSON 失败", level: .error)
            throw NSError(domain: "UpdateService", code: 1, userInfo: [NSLocalizedDescriptionKey: "更新信息请求失败"])
        }
        let payload: UpdatePayload
        do {
            payload = try JSONDecoder().decode(UpdatePayload.self, from: data)
        } catch {
            LogCenter.log("[更新] 解析更新 JSON 失败：\(error.localizedDescription)", level: .error)
            throw error
        }
        let currentVersion = currentVersionString()
        let currentBuild = currentBuildString()
        LogCenter.log("[更新] 当前 \(currentVersion)(\(currentBuild))，最新 \(payload.latest.version)(\(payload.latest.build))")
        let result = evaluate(payload, currentVersion: currentVersion, currentBuild: currentBuild)
        switch result {
        case .upToDate:
            LogCenter.log("[更新] 已是最新版本")
        case .updateAvailable(_, let mandatory):
            LogCenter.log("[更新] 有可用更新，低于最低版本：\(mandatory)")
        }
        return result
    }

    /// 先比较发布版本。同版本仅在构建号可比较时允许补发，旧包的点分构建号不能当成 0。
    static func evaluate(_ payload: UpdatePayload, currentVersion: String, currentBuild: String) -> CheckResult {
        // 重构版从 1.0.0 起算。旧仓库的 wallpaper.app 与云屿是两个应用，不参与新版的最低版本判断。
        let download = payload.latest.downloadURL
        let version = payload.latest.version
        if download.host == "github.com",
           download.path.hasSuffix("/wallpaper/releases/download/v\(version)/wallpaper-\(version).dmg") {
            return .upToDate
        }

        /// 最新版本和最低版本采用同一顺序，避免旧版本的高构建号触发降级或强制更新。
        func isOlder(than version: String, build: Int) -> Bool {
            switch compareVersion(currentVersion, version) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame:
                guard let local = Int(currentBuild), local > 0 else { return false }
                return local < build
            }
        }

        guard isOlder(than: payload.latest.version, build: payload.latest.build) else { return .upToDate }
        let mandatory = payload.minimum.map { isOlder(than: $0.version, build: $0.build) } ?? false
        return .updateAvailable(release: payload.latest, isMandatory: mandatory)
    }

    static func openDownload(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func downloadUpdate(_ release: UpdateRelease, progress: @escaping @MainActor @Sendable (Double) -> Void) async -> DownloadResult {
        LogCenter.log("[更新] 开始下载更新包：\(release.downloadURL.absoluteString)")
        let downloadDir: URL
        do {
            downloadDir = try resolveDownloadDirectory()
        } catch {
            LogCenter.log("[更新] 获取下载目录失败：\(error.localizedDescription)", level: .error)
            return .failure(error)
        }
        let delegate = DownloadDelegate { value in
            LogCenter.log("[更新] 下载进度：\(Int(value * 100))%")
            progress(value)
        }
        let session = URLSession(configuration: .default)
        defer { session.finishTasksAndInvalidate() } // 下载结束后释放会话资源
        let tempURL: URL
        do {
            (tempURL, _) = try await session.download(from: release.downloadURL, delegate: delegate)
        } catch {
            LogCenter.log("[更新] 下载失败：\(error.localizedDescription)", level: .error)
            return .failure(error)
        }

        do {
            let fileName = release.downloadURL.lastPathComponent
            let didAccess = downloadDir.startAccessingSecurityScopedResource()
            defer { if didAccess { downloadDir.stopAccessingSecurityScopedResource() } }
            let target = downloadDir.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: tempURL, to: target)
            LogCenter.log("[更新] 下载完成：\(target.path)")
            return .success(fileURL: target)
        } catch {
            LogCenter.log("[更新] 保存下载文件失败：\(error.localizedDescription)", level: .error)
            return .failure(error)
        }
    }

    static func revealInFinder(_ url: URL) {
        LogCenter.log("[更新] 在 Finder 中显示下载文件：\(url.lastPathComponent)")
        NSWorkspace.shared.activateFileViewerSelecting([url])
        if !FileManager.default.fileExists(atPath: url.path) {
            LogCenter.log("[更新] 下载文件不存在，改为打开目录：\(url.deletingLastPathComponent().path)", level: .warning)
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    static func currentVersionString() -> String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// 保留原始构建号供诊断及更新比较使用，区分旧格式和真实的数字构建号。
    static func currentBuildString() -> String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "未知"
    }

    static func compareVersion(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        let maxCount = max(left.count, right.count)
        for index in 0..<maxCount {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func resolveDownloadDirectory() throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if let downloads {
            let isSandboxPath = downloads.path.contains("/Library/Containers/")
            if !isSandboxPath, FileManager.default.isWritableFile(atPath: downloads.path) {
                LogCenter.log("[更新] 使用系统下载文件夹：\(downloads.path)")
                return downloads
            }
            if isSandboxPath {
                LogCenter.log("[更新] 检测到沙盒下载目录，尝试申请用户下载文件夹权限", level: .warning)
            } else {
                LogCenter.log("[更新] 下载文件夹无权限，申请用户授权", level: .warning)
            }
        }
        do {
            return try requestDownloadDirectory(defaultURL: downloads)
        } catch {
            if let downloads {
                LogCenter.log("[更新] 用户未授权，回退使用下载目录：\(downloads.path)", level: .warning)
                return downloads
            }
            throw error
        }
    }

    @MainActor
    private static func requestDownloadDirectory(defaultURL: URL?) throws -> URL {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = defaultURL
        panel.message = "需要访问“下载”文件夹以保存更新包，请选择下载文件夹。"
        let result = panel.runModal()
        if result == .OK, let url = panel.url {
            LogCenter.log("[更新] 用户授权下载目录：\(url.path)")
            return url
        }
        throw NSError(domain: "UpdateService", code: 3, userInfo: [NSLocalizedDescriptionKey: "用户取消选择下载目录"])
    }
}

// DownloadDelegate：在任意回调队列接收进度，并安全地交给主 actor 更新界面。
nonisolated private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let onProgress: @MainActor @Sendable (Double) -> Void
    private let lastLoggedPercent = Mutex<Int>(-1) // 可变进度通过锁保护，满足 Sendable 要求

    // init：固定进度回调，避免下载过程中跨队列修改闭包。
    init(onProgress: @escaping @MainActor @Sendable (Double) -> Void) {
        self.onProgress = onProgress
        super.init()
    }

    // urlSession：临时文件和下载结果由 URLSession 的异步下载接口统一返回。
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    }

    // urlSession：按整数百分比去重，通过主 actor 回调发送下载进度。
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        let percent = Int(progress * 100)
        let shouldReport = lastLoggedPercent.withLock { lastLoggedPercent in
            guard percent != lastLoggedPercent else { return false }
            lastLoggedPercent = percent
            return true
        }
        guard shouldReport else { return }
        Task { @MainActor [onProgress] in
            onProgress(progress)
        }
    }
}
