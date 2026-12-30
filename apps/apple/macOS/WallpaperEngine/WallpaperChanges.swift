import AppKit
import Observation
import SwiftData

/// 统一手动、菜单栏和规则换图。历史归属素材库，撤销只在本次进程内保留最后一次手动操作。
@MainActor
@Observable
final class WallpaperChanges {
    static let shared = WallpaperChanges(desktop: .shared, video: .shared)

    /// 记录成功换图的来源，沿用已有历史表，不增加偏好或数据库字段。
    enum Origin: String {
        case manual = "手动设置", random = "随机更换", rule = "自动切换", undo = "撤销换图"
    }

    /// 提示生命周期与撤销分离，提示消失后仍可用系统撤销命令。
    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        let expires = Date.now.addingTimeInterval(4)
    }

    /// 保存受影响的原图和视频范围，撤销前逐屏比对应用后的状态。
    private struct Snapshot: Equatable {
        let screens: Set<String>
        let images: [String: DesktopImageSource]
        let video: VideoWallpaperService.Playback?
    }

    /// 单步撤销只恢复本次覆盖的静态图片，视频覆盖层关闭时沿用现有的系统桌面。
    private struct Change {
        let id = UUID()
        let before: Snapshot
        let after: Snapshot
        let affected: Set<String>
        let replacesImage: Bool
    }

    private let desktop: DesktopAtmosphereService
    private let video: VideoWallpaperService
    private var change: Change?
    private(set) var busy = false
    private(set) var notice: Notice?
    var undoID: UUID? { change?.id }

    /// 注入桌面和播放后端，检查使用模拟显示器，不触碰正式壁纸。
    init(desktop: DesktopAtmosphereService, video: VideoWallpaperService) {
        self.desktop = desktop
        self.video = video
    }

    /// 除可见的视频外，底层静态图、断开后的重连目标也不能移除。
    func protectedIDs(in items: [MediaItem]) -> Set<UUID> {
        let paths = Set(desktop.protectedImages.map(Self.path))
        let videoID = video.playback?.itemID
        return Set(items.compactMap { item in
            if item.id == videoID || paths.contains(Self.path(item.fileURL)) { return item.id }
            guard item.bookmarkData != nil, let token = try? MediaAccessService.beginAccess(for: item) else { return nil }
            defer { token.stopAccess() }
            return paths.contains(Self.path(token.url)) ? item.id : nil
        })
    }

    /// 对指定屏幕剔除正在展示的文件，只有一个可用选择时允许重复。
    func alternatives(_ items: [MediaItem], on screenID: String?) -> [MediaItem] {
        let ids = desktop.screenIDs.filter { screenID == nil || screenID == $0 }
        var paths = Set<String>()
        var playing = Set<UUID>()
        for id in ids {
            if let itemID = video.playingItemID(on: id) { playing.insert(itemID) }
            else if let url = desktop.originalImageURL(for: id) { paths.insert(Self.path(url)) }
        }
        let filtered = items.filter { !playing.contains($0.id) && !paths.contains(Self.path($0.fileURL)) }
        return filtered.isEmpty ? items : filtered
    }

    /// 对比实际文件路径，避免 /var 和 /private/var 的差异导致重复或误移除。
    private static func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// 快照仅在换图或撤销时读取，无需常驻轮询系统。
    private func snapshot() -> Snapshot {
        let screens = Set(desktop.screenIDs)
        var images: [String: DesktopImageSource] = [:]
        for id in screens { images[id] = desktop.originalImage(for: id) }
        return Snapshot(screens: screens, images: images, video: video.playback)
    }

    /// 只在系统成功写入后撤下该屏视频。多屏中途失败时仍登记已写入的屏幕。
    func apply(_ item: MediaItem, to screenID: String?, fit: FitMode, origin: Origin, in context: ModelContext) async throws {
        try Task.checkCancellation()
        guard !busy else { throw WallpaperService.WallpaperError.setFailed("正在更换壁纸，请稍后再试。") }
        let before = snapshot()
        let targets = before.screens.filter { screenID == nil || $0 == screenID }
        guard !targets.isEmpty else { throw WallpaperService.WallpaperError.setFailed("目标屏幕已断开，请重新选择显示器。") }
        busy = true
        defer { busy = false }
        var applied: Set<String> = []
        var failure: Error?
        var appliedURL: URL?
        do {
            switch item.type {
            case .image:
                let token = try MediaAccessService.beginAccess(for: item)
                defer { token.stopAccess() }
                appliedURL = token.url
                try await WallpaperService.applyImage(url: token.url, to: screenID, fitMode: fit, desktop: desktop) {
                    applied.insert($0)
                }
            case .video:
                try video.applyVideo(item: item, fitMode: fit, screenID: screenID)
                applied = targets
            }
        } catch {
            guard !applied.isEmpty else { throw error }
            failure = error
        }
        if item.type == .image {
            if applied == targets { video.stopForImage(on: screenID) }
            else { for id in applied { video.stopForImage(on: id) } }
            CurrentWallpaperStore.shared.setCurrent(item: item)
        }
        let after = snapshot()
        // 再次应用相同壁纸并未改变桌面，保留上次有效撤销。外部或自动换图后丢弃旧快照。
        if origin == .rule || after != before || change?.after != after { change = nil }
        notice = nil
        if origin != .rule {
            var affected = applied
            if item.type == .video, let old = before.video {
                affected.formUnion(before.screens.filter(old.includes))
            }
            if before != after, before.screens == after.screens,
               item.type == .video || applied.allSatisfy({ id in
                   guard let old = before.images[id], let new = after.images[id], let appliedURL else { return false }
                   return FileManager.default.isReadableFile(atPath: old.url.path)
                       && Self.path(new.url) == Self.path(appliedURL)
               }) {
                change = Change(before: before, after: after, affected: affected, replacesImage: item.type == .image)
            }
            let target = screenID.flatMap { ScreenHelper.screenByID($0)?.localizedName }
            notice = Notice(text: failure != nil ? "已更换 \(applied.count) 块屏幕" : target.map { "已应用到 \($0)" } ?? "已更换壁纸")
        }
        record(applied.map { ($0, item) }, origin: origin, in: context)
        if let failure { throw failure }
    }

    /// 从原来的上下文查找视频，先校验文件和桌面，再恢复各屏。外部换图后拒绝覆盖。
    func undo(in context: ModelContext) async throws {
        guard !busy, let change else { return }
        busy = true
        defer { busy = false }
        self.change = nil
        notice = nil
        let current = snapshot()
        let before = change.before
        guard current.screens == change.after.screens, current.video == change.after.video,
              change.affected.allSatisfy({ current.images[$0] == change.after.images[$0] }) else {
            throw WallpaperService.WallpaperError.setFailed("桌面或显示器已变化，无法撤销。")
        }
        let items = try context.fetch(FetchDescriptor<MediaItem>())
        let oldVideo = items.first { $0.id == before.video?.itemID }
        if let playback = before.video, playback != current.video {
            guard let oldVideo, before.screens.contains(where: playback.includes) else {
                throw WallpaperService.WallpaperError.setFailed("原视频或目标屏幕不可用。")
            }
            let token = try MediaAccessService.beginAccess(for: oldVideo)
            defer { token.stopAccess() }
            guard FileManager.default.isReadableFile(atPath: token.url.path) else {
                throw WallpaperService.WallpaperError.setFailed("原视频无法读取。")
            }
        }
        var restored: Set<String> = []
        defer {
            let entries: [(String, MediaItem)] = restored.compactMap { id in
                if let videoID = video.playingItemID(on: id) {
                    return items.first { $0.id == videoID }.map { (id, $0) }
                }
                guard let url = desktop.originalImageURL(for: id) else { return nil }
                let path = Self.path(url)
                return items.first { Self.path($0.fileURL) == path }.map { (id, $0) }
            }
            if !restored.isEmpty {
                if let item = entries.first?.1 { CurrentWallpaperStore.shared.setCurrent(item: item) }
                else { CurrentWallpaperStore.shared.clear() }
                record(entries, origin: .undo, in: context)
            }
        }
        if change.replacesImage {
            let sources = before.images.filter { change.affected.contains($0.key) }
            guard sources.values.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.url.path) }) else {
                throw WallpaperService.WallpaperError.setFailed("原壁纸无法读取。")
            }
            try await desktop.applyImages(sources) { restored.insert($0) }
        }
        if before.video != current.video {
            if let playback = before.video, let oldVideo {
                try video.applyVideo(item: oldVideo, fitMode: playback.fit, screenID: playback.targetID, excluding: playback.excluded)
                if playback.paused { video.pauseAll() } else { video.resumeAll() }
            } else {
                video.stopAll()
            }
        }
        restored = change.affected
        notice = Notice(text: "已撤销更换壁纸")
    }

    /// 界面和系统命令共享错误反馈，撤销失败时不再重放过期快照。
    func requestUndo(in context: ModelContext) {
        Task {
            do { try await undo(in: context) }
            catch {
                LogCenter.log("[壁纸] 撤销失败：\(error.localizedDescription)", level: .error)
                notice = Notice(text: error.localizedDescription)
            }
        }
    }

    /// 到期时只关闭原提示，连续换图不会被上一次的计时器打断。
    func dismiss(_ id: UUID) {
        if notice?.id == id { notice = nil }
    }

    /// 使用同一时间标记本次操作，每块实际换图的显示器各写一条。持久化错误不能误报系统换图失败。
    private func record(_ entries: [(String, MediaItem)], origin: Origin, in context: ModelContext) {
        guard !entries.isEmpty else { return }
        let date = Date()
        for (id, item) in entries {
            item.lastUsedAt = date
            context.insert(History(media: item, screenID: id, appliedAt: date, result: origin.rawValue))
        }
        do { try context.save() }
        catch {
            LogCenter.log("[壁纸] 使用记录保存失败：\(error.localizedDescription)", level: .error)
            notice = Notice(text: "已更换壁纸，使用记录保存失败")
        }
    }
}
