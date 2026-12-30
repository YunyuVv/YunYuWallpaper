import Foundation
import Photos
import SwiftUI

/// 导出到文件与保存到相册共用同一个下载和完整性校验流程。
enum SaveDestination {
    case photos, share
}

/// 同一详情内的相册保存和分享使用同一目录，复用前由共享下载器再次核对文件。
final class DownloadFolder: Sendable {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)

    /// 当前作品和系统分享面板均释放后清理，避免翻页时过早移走文件。
    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// 分享期间持有已校验文件所在的目录。
struct ExportedFile: Identifiable {
    let url: URL
    let folder: DownloadFolder
    var id: URL { url }
}

/// 每个详情的独立传输状态。成品仅写入本次预览的临时目录，不保存带签名的链接。
@Observable @MainActor
final class WallpaperDownload {
    private(set) var progress = 0
    private(set) var saving = false
    private(set) var savedIDs: Set<String> = []
    private(set) var task: Task<Void, Never>?
    private var requestID: UUID?
    private let folder = DownloadFolder()
    var exported: ExportedFile?
    var failure: String?
    var denied = false
    var busy: Bool { task != nil }

    /// 用户主动选择目标后才下载，权限不足时仍可改用分享面板。
    func start(_ destination: SaveDestination, asset: YunYuAsset, work: YunYuWork, service: YunYuCatalogService) {
        guard !busy, exported == nil else { return }
        let token = UUID()
        requestID = token
        progress = 0
        failure = nil
        denied = false
        task = Task {
            defer {
                saving = false
                requestID = nil
                task = nil
            }
            if destination == .photos {
                let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                guard !Task.isCancelled else { return }
                guard access == .authorized || access == .limited else {
                    denied = true
                    failure = "无法添加到相册，可在设置中允许添加照片，或改用分享。"
                    return
                }
            }
            do {
                let file = try await service.download(asset, title: work.title, directory: folder.url, workID: work.id) {
                    [weak transfer = self] value in
                    Task { @MainActor in
                        guard let transfer, transfer.requestID == token else { return }
                        transfer.progress = max(transfer.progress, value)
                    }
                }
                try Task.checkCancellation()
                if destination == .share {
                    exported = ExportedFile(url: file, folder: folder)
                } else {
                    saving = true
                    try await Self.save(file, isVideo: asset.isVideo)
                    savedIDs.insert(asset.sha256)
                }
            } catch {
                guard !Task.isCancelled else { return }
                failure = saving ? "无法写入相册，请检查可用空间或改用分享。" : YunYuError.message(for: error)
            }
        }
    }

    /// 系统相册写入已提交后等待回执，避免显示取消但实际仍写入。
    func cancel() {
        if !saving { task?.cancel() }
    }

    /// PhotoKit 在私有队列执行写入，闭包只捕获原文件地址和类型，不能继承主线程隔离。
    private nonisolated static func save(_ url: URL, isVideo: Bool) async throws {
        try await PHPhotoLibrary.shared().performChanges { @Sendable in
            PHAssetCreationRequest.forAsset().addResource(with: isVideo ? .video : .photo, fileURL: url, options: nil)
        }
    }
}

/// 使用系统活动面板，支持存储到“文件”、隔空投送和分享。
struct FileActivity: UIViewControllerRepresentable {
    let file: ExportedFile

    /// 创建活动面板时只提供经过校验的本地文件。
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.excludedActivityTypes = [.saveToCameraRoll]
        controller.completionWithItemsHandler = { [folder = file.folder] _, _, _, _ in
            withExtendedLifetime(folder) {}
        }
        return controller
    }

    /// 活动进行时维持相同的文件和控制器。
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
