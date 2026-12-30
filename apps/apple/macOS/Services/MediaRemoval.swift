import Foundation
import SwiftData

/// 将移除记录与移到废纸篓分开。确认前后都检查同一批 ID、文件身份和桌面占用。
struct MediaRemoval {
    /// 用文件系统编号和文件编号识别同一路径下被替换的文件及共享引用。
    struct FileID: Hashable {
        let volume: UInt64
        let number: UInt64

        /// 只接受普通文件，不跟随软链接移除目标。
        init?(_ url: URL) {
            guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
                  values[.type] as? FileAttributeType == .typeRegular,
                  let volume = values[.systemNumber] as? NSNumber,
                  let number = values[.systemFileNumber] as? NSNumber else { return nil }
            self.volume = volume.uint64Value
            self.number = number.uint64Value
        }
    }

    /// 弹窗期间不保存可变的 SwiftData 实例，也不依赖列表下标。
    struct Plan {
        let ids: Set<UUID>
        let files: [URL: FileID]
        var canTrash: Bool { !files.isEmpty }
    }

    /// 安全检查失败时保留全部记录，不自动降级为其他移除方式。
    enum Failure: LocalizedError {
        case inUse, changed, recovery
        var errorDescription: String? {
            switch self {
            case .inUse: "所选壁纸正在使用，请更换壁纸后再移除。"
            case .changed: "素材或文件状态已变化，请重新选择。"
            case .recovery: "移除未完成，部分文件仍在废纸篓中，请从访达恢复。"
            }
        }
    }

    var directory = AppDataPaths.current.media
    var changes = WallpaperChanges.shared
    var moveToTrash: (URL) throws -> URL = { url in
        var destination: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
        guard let destination else { throw Failure.recovery }
        return destination as URL
    }

    /// 外部书签、缺失文件、链接、目录或其他记录仍在引用的文件，只允许移除记录。
    func plan(_ ids: Set<UUID>, in context: ModelContext) throws -> Plan {
        let items = try context.fetch(FetchDescriptor<MediaItem>())
        let chosen = items.filter { ids.contains($0.id) }
        guard !ids.isEmpty, chosen.count == ids.count else { throw Failure.changed }
        guard !changes.busy, changes.protectedIDs(in: chosen).isEmpty else { throw Failure.inUse }
        let recordsOnly = Plan(ids: ids, files: [:])
        let root = directory.standardizedFileURL
        guard root.resolvingSymlinksInPath().path == root.path,
              (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { return recordsOnly }
        var files: [URL: FileID] = [:]
        for item in chosen {
            let url = item.fileURL.standardizedFileURL
            guard item.bookmarkData == nil, url.isFileURL, url.deletingLastPathComponent().path == root.path,
                  url.resolvingSymlinksInPath().path == url.path, let file = FileID(url) else { return recordsOnly }
            files[url] = file
        }
        let selectedFiles = Set(files.values)
        for item in items where !ids.contains(item.id) {
            let token = try? MediaAccessService.beginAccess(for: item)
            defer { token?.stopAccess() }
            let url = (token?.url ?? item.fileURL).resolvingSymlinksInPath()
            if let id = FileID(url), selectedFiles.contains(id) { return recordsOnly }
        }
        return Plan(ids: ids, files: files)
    }

    /// 先保存其他编辑，再成批处理。文件移动或数据库写入失败时仅回退本批，绝不永久删除。
    func perform(_ pending: Plan, trash: Bool, in context: ModelContext) throws {
        if context.hasChanges { try context.save() }
        let checked = try plan(pending.ids, in: context)
        guard !trash || (checked.canTrash && checked.files == pending.files) else { throw Failure.changed }
        let chosen = try context.fetch(FetchDescriptor<MediaItem>()).filter { checked.ids.contains($0.id) }
        var moved: [(original: URL, destination: URL)] = []
        do {
            if trash {
                for (url, file) in checked.files {
                    guard FileID(url) == file else { throw Failure.changed }
                    moved.append((url, try moveToTrash(url)))
                }
            }
            // 旧库是单向关系，删除素材本身不会让已加载的相册和历史立即失去引用。
            for album in try context.fetch(FetchDescriptor<Album>()) where album.items.contains(where: { checked.ids.contains($0.id) }) {
                album.items.removeAll { checked.ids.contains($0.id) }
            }
            let ids = Array(checked.ids)
            let linked = FetchDescriptor<History>(predicate: #Predicate { row in
                row.media.flatMap { ids.contains($0.id) } == true
            })
            for row in try context.fetch(linked) { row.media = nil }
            for item in chosen { context.delete(item) }
            try context.save()
            LogCenter.log("[素材] 已移除 \(chosen.count) 条记录，移到废纸篓 \(moved.count) 个文件")
        } catch {
            context.rollback()
            var failed = false
            for (original, destination) in moved.reversed() {
                do { try FileManager.default.moveItem(at: destination, to: original) }
                catch { failed = true }
            }
            if failed { throw Failure.recovery }
            throw error
        }
    }
}
