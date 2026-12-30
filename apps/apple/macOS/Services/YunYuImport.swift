import Foundation
import SwiftData

extension MediaImportService {
    /// 按文件大小预筛选，限制在当前版本的摘要目录内。实际复用时还需比对完整路径。
    private static func yunYuRecords(_ asset: YunYuAsset, context: ModelContext) throws -> [MediaItem] {
        let size = asset.sizeBytes
        let query = FetchDescriptor<MediaItem>(predicate: #Predicate { $0.sizeBytes == size })
        return try context.fetch(query).filter { item in
            let folder = item.fileURL.deletingLastPathComponent()
            return folder.lastPathComponent == asset.sha256 &&
                folder.deletingLastPathComponent().lastPathComponent == "YunYu" &&
                item.fileURL.pathExtension == asset.fileExtension
        }
    }

    /// 只认已登记且仍能通过完整性校验的本机成品，作品改名不影响状态。
    static func hasYunYu(_ asset: YunYuAsset, service: YunYuCatalogService, context: ModelContext) async throws -> Bool {
        for record in try yunYuRecords(asset, context: context) {
            if try await service.isValidCopy(record.fileURL, asset: asset) { return true }
        }
        return false
    }

    /// 已校验文件位于素材库内，使用同一容器登记元数据，不再复制大文件或跨线程传递 SwiftData 对象。
    static func importYunYu(_ asset: YunYuAsset, title: String, category: String, service: YunYuCatalogService,
                            context: ModelContext, directory: URL? = nil, workID: String? = nil,
                            progress: (@Sendable (Int) -> Void)? = nil) async throws -> MediaItem {
        let root = try directory ?? appMediaDirectory()
        let file = try await service.download(asset, title: title, directory: root, workID: workID, progress: progress)
        try Task.checkCancellation()
        // SwiftData 对 URL 的存储表示可能不同，先按大小缩小范围，再核对摘要目录内的标准路径。
        let path = file.resolvingSymlinksInPath().standardizedFileURL.path
        if let existing = try yunYuRecords(asset, context: context).first(where: {
            $0.fileURL.resolvingSymlinksInPath().standardizedFileURL.path == path
        }) { return existing }
        let item = MediaItem(type: asset.isVideo ? .video : .image, fileURL: file, width: Double(asset.width),
                             height: Double(asset.height), duration: asset.durationMs.map { Double($0) / 1000 },
                             frameRate: asset.frameRate.map(Double.init), sizeBytes: asset.sizeBytes,
                             tags: "云屿图库," + category + "," + title)
        context.insert(item)
        do {
            try context.save()
            if directory == nil { LogCenter.log("[云屿图库] 已加入我的壁纸") }
            return item
        } catch {
            context.delete(item)
            throw error
        }
    }
}
