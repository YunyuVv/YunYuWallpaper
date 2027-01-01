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
    static func localYunYu(_ asset: YunYuAsset, service: YunYuCatalogService, context: ModelContext) async throws -> URL? {
        for record in try yunYuRecords(asset, context: context) {
            if try await service.isValidCopy(record.fileURL, asset: asset) { return record.fileURL }
        }
        return nil
    }

    /// 已校验文件位于素材库内，使用同一容器登记元数据，不再复制大文件或跨线程传递 SwiftData 对象。
    static func importYunYu(_ asset: YunYuAsset, title: String, category: String, service: YunYuCatalogService,
                            context: ModelContext, directory: URL? = nil, work: YunYuWork? = nil,
                            progress: (@Sendable (Int) -> Void)? = nil) async throws -> MediaItem {
        let root = try directory ?? appMediaDirectory()
        let file = try await service.download(asset, title: title, directory: root, workID: work?.id, progress: progress)
        try Task.checkCancellation()
        // SwiftData 对 URL 的存储表示可能不同，先按大小缩小范围，再核对摘要目录内的标准路径。
        let path = file.resolvingSymlinksInPath().standardizedFileURL.path
        if let existing = try yunYuRecords(asset, context: context).first(where: {
            $0.fileURL.resolvingSymlinksInPath().standardizedFileURL.path == path
        }) {
            if let work, existing.catalogKey == nil || existing.catalogKey == service.source + "|" + work.id {
                try DesktopFavorites.link(existing, source: service.source, work: work, context: context)
                try context.save()
            }
            return existing
        }
        let item = MediaItem(type: asset.isVideo ? .video : .image, fileURL: file, width: Double(asset.width),
                             height: Double(asset.height), duration: asset.durationMs.map { Double($0) / 1000 },
                             frameRate: asset.frameRate.map(Double.init), sizeBytes: asset.sizeBytes,
                             tags: "云屿图库," + category + "," + title)
        if let work { try DesktopFavorites.link(item, source: service.source, work: work, context: context) }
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

/// 本机只按已核验的图库来源和作品标识关联收藏，不用文件名猜测，也不向服务器同步。
enum DesktopFavorites {
    /// 作品摘要保留确切的来源，跨服务器同名作品不能用字符串拆分推断归属。
    private struct Metadata: Codable {
        let source: String
        let work: YunYuWork
    }

    /// 首次建立关联时继承在线爱心或已有版本的收藏，普通本地素材保持独立。
    static func link(_ item: MediaItem, source: String, work: YunYuWork, context: ModelContext) throws {
        let key = source + "|" + work.id
        let snapshots = FetchDescriptor<YunYuFavorite>(predicate: #Predicate { $0.key == key })
        let saved = try context.fetchCount(snapshots) > 0
        let linked = try copies(key, context: context)
        let metadata = try JSONEncoder().encode(Metadata(source: source, work: work))
        item.catalogKey = key
        item.catalogMetadata = metadata
        item.isFavorite = item.isFavorite || saved || linked.contains(where: \.isFavorite)
        for copy in linked {
            copy.catalogMetadata = metadata
            if item.isFavorite { copy.isFavorite = true }
        }
        if item.isFavorite && !saved { context.insert(YunYuFavorite(work: work, source: source)) }
    }

    /// 升级前仅有关联键的收藏在再次展示对应作品时补齐快照，不按名称推断来源。
    static func repair(_ work: YunYuWork, source: String, context: ModelContext) throws {
        let key = source + "|" + work.id
        guard let first = try copies(key, context: context).first(where: \.isFavorite) else { return }
        try link(first, source: source, work: work, context: context)
        try context.save()
    }

    /// 查找同一作品的其他分辨率，排除未登记来源的同名文件。
    private static func copies(_ key: String, context: ModelContext) throws -> [MediaItem] {
        try context.fetch(FetchDescriptor<MediaItem>(predicate: #Predicate { $0.catalogKey == key }))
    }

    /// 在线入口保存作品快照。主动取消时同步所有已下载版本，移除本地文件不删除在线快照。
    static func toggle(_ work: YunYuWork, source: String, context: ModelContext) throws {
        let key = source + "|" + work.id
        let local = try copies(key, context: context)
        let snapshot = try context.fetch(FetchDescriptor<YunYuFavorite>(predicate: #Predicate { $0.key == key })).first
        if snapshot != nil || local.contains(where: \.isFavorite) {
            try save(local, value: false, removing: snapshot.map { [$0] } ?? [], context: context)
        } else {
            try save(local, value: true, removing: [], adding: [YunYuFavorite(work: work, source: source)], context: context)
        }
    }

    /// 本地单选和批量操作都按作品更新；未下载的在线作品不进入本地批量选择。
    static func set(_ items: [MediaItem], value: Bool, context: ModelContext) throws {
        let keys = Set(items.compactMap(\.catalogKey))
        let linked = try keys.flatMap { try copies($0, context: context) }
        let local = items.filter { $0.catalogKey == nil } + linked
        let existing = keys.isEmpty ? [] : try context.fetch(FetchDescriptor<YunYuFavorite>()).filter { keys.contains($0.key) }
        var missing = keys.subtracting(existing.map(\.key))
        var additions: [YunYuFavorite] = []
        if value {
            for copy in linked {
                guard let key = copy.catalogKey, missing.contains(key), let data = copy.catalogMetadata,
                      let metadata = try? JSONDecoder().decode(Metadata.self, from: data),
                      key == metadata.source + "|" + metadata.work.id else { continue }
                additions.append(YunYuFavorite(work: metadata.work, source: metadata.source))
                missing.remove(key)
            }
        }
        try save(local, value: value, removing: value ? [] : existing, adding: additions, context: context)
    }

    /// 一次提交所有相关改动，失败只回退本次涉及的爱心和快照。
    private static func save(_ items: [MediaItem], value: Bool, removing: [YunYuFavorite], adding: [YunYuFavorite] = [], context: ModelContext) throws {
        let changed = items.filter { $0.isFavorite != value }
        for item in changed { item.isFavorite = value }
        for snapshot in adding { context.insert(snapshot) }
        for snapshot in removing { context.delete(snapshot) }
        do { try context.save() }
        catch {
            for item in changed { item.isFavorite = !value }
            for snapshot in adding { context.delete(snapshot) }
            for snapshot in removing { context.insert(snapshot) }
            throw error
        }
    }

    /// 合并视图优先展示本地可直接使用的版本，保留来源筛选中的全部文件。
    static func distinct(_ items: [MediaItem]) -> [MediaItem] {
        var seen = Set<String>()
        return items.filter { item in
            guard let key = item.catalogKey else { return true }
            return seen.insert(key).inserted
        }
    }
}
