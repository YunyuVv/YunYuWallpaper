import AppKit
import AVFoundation
import SwiftData

/// 离屏视频表面仅用于验证播放意图，不在用户桌面创建真实窗口。
private final class ChangeCheckSurface: VideoWallpaperSurface {
    let videoLayer = AVPlayerLayer()
    let visible = false
    var visibilityChanged: (() -> Void)?
    /// 模拟表面没有窗口，无需调整实际位置。
    func resize(to frame: CGRect) {}
    /// 播放器应由会话在关闭前释放。
    func close() { precondition(videoLayer.player == nil) }
}

/// 使用临时 SwiftData、虚拟桌面和临时废纸篓检查用户操作，不调用系统换图或移到废纸篓。
enum WallpaperChangeChecks {
    /// 检查多屏、部分失败、撤销、规则与视频切换。
    static func run(root: URL, renderer: DesktopWallpaperRenderer, first: DesktopImageSource,
                    second: URL, display: DesktopAtmosphereDisplay) async throws {
        let schema = Schema([MediaItem.self, Album.self, History.self, Rule.self])
        let configuration = ModelConfiguration(schema: schema, url: root.appending(path: "checks.store"))
        let container = try ModelContainer(for: schema, configurations: configuration)
        let context = container.mainContext
        let a = MediaItem(type: .image, fileURL: first.url)
        let b = MediaItem(type: .image, fileURL: second)
        let c = MediaItem(type: .image, fileURL: root.appending(path: "other.png"))
        try FileManager.default.copyItem(at: first.url, to: c.fileURL)
        for item in [a, b, c] { context.insert(item) }
        try context.save()
        let access = MemoryDesktopAccess()
        let other = DesktopAtmosphereDisplay(id: "second", size: display.size, pixelSize: display.pixelSize,
                                             visibleRect: display.visibleRect)
        access.screens = [display, other]
        access.images = ["first": first, "second": DesktopImageSource(url: second, options: first.options)]
        let original = access.images
        let desktop = DesktopAtmosphereService(access: access, renderer: renderer, stateURL: root.appending(path: "changes.json"))
        let domain = "wallpaper.changes.\(UUID())"
        let defaults = UserDefaults(suiteName: domain)!
        let video = VideoWallpaperService(defaults: defaults, displays: {
            Dictionary(uniqueKeysWithValues: access.screens.map { ($0.id, $0.visibleRect) })
        }, makeSurface: { _ in ChangeCheckSurface() }, desktop: desktop)
        defer {
            video.stopAll()
            desktop.stop()
            CurrentWallpaperStore.shared.clear()
            defaults.removePersistentDomain(forName: domain)
        }
        let service = WallpaperChanges(desktop: desktop, video: video)
        precondition(service.alternatives([a, b, c], on: nil).map(\.id) == [c.id])
        precondition(service.alternatives([a, b], on: "first").map(\.id) == [b.id])
        precondition(service.alternatives([a], on: "first").count == 1)
        try await service.apply(c, to: nil, fit: .stretch, origin: .manual, in: context)
        let history = try context.fetch(FetchDescriptor<History>())
        precondition(history.count == 2 && Set(history.map(\.screenID)) == ["first", "second"])
        precondition(history.allSatisfy { $0.media?.id == c.id && $0.appliedAt == c.lastUsedAt })
        precondition(service.undoID != nil && !service.busy)
        try await service.undo(in: context)
        precondition(access.images == original && service.undoID == nil)
        let restored = try context.fetchCount(FetchDescriptor<History>())
        precondition(restored == 4)
        do {
            try await service.apply(a, to: "unplugged", fit: .fit, origin: .manual, in: context)
            preconditionFailure("断开后不可回退到全屏")
        } catch {}
        access.blocked = "second"
        do {
            try await service.apply(c, to: nil, fit: .fill, origin: .random, in: context)
            preconditionFailure("第二屏应报告失败")
        } catch {}
        let partial = try context.fetchCount(FetchDescriptor<History>())
        precondition(partial == 5 && access.images["second"] == original["second"])
        access.blocked = nil
        try await service.undo(in: context)
        precondition(access.images == original)
        try await service.apply(c, to: "first", fit: .fill, origin: .manual, in: context)
        access.images["first"] = original["second"]
        do {
            try await service.undo(in: context)
            preconditionFailure("不能覆盖外部换图")
        } catch {}
        precondition(access.images["first"] == original["second"])
        try await service.apply(a, to: "first", fit: .fit, origin: .manual, in: context)
        try await service.apply(b, to: "first", fit: .fit, origin: .rule, in: context)
        precondition(service.undoID == nil && service.notice == nil)
        let movie = MediaItem(type: .video, fileURL: root.appending(path: "simulation.mov"))
        try Data().write(to: movie.fileURL)
        context.insert(movie)
        try await service.apply(movie, to: nil, fit: .fit, origin: .manual, in: context)
        let lastUndo = service.undoID
        try await service.apply(movie, to: nil, fit: .fit, origin: .manual, in: context)
        precondition(lastUndo != nil && lastUndo == service.undoID, "重复设置不应覆盖最后一次有效撤销")
        video.pauseAll()
        try await service.apply(c, to: "first", fit: .fill, origin: .manual, in: context)
        precondition(video.playingItemID(on: "first") == nil && video.playingItemID(on: "second") == movie.id)
        precondition(service.protectedIDs(in: [a, b, c, movie]) == [b.id, c.id, movie.id])
        try await service.undo(in: context)
        precondition(video.playingItemID(on: "first") == movie.id && video.isManuallyPaused)
        try await service.apply(a, to: nil, fit: .center, origin: .manual, in: context)
        precondition(!video.isActive)
        try await service.undo(in: context)
        precondition(video.isManuallyPaused && video.playback?.assignment(on: "second")?.fit == .fit)
        let secondVideo = MediaItem(type: .video, fileURL: root.appending(path: "second.mov"))
        try Data().write(to: secondVideo.fileURL)
        context.insert(secondVideo)
        try await service.apply(secondVideo, to: "second", fit: .fill, origin: .manual, in: context)
        precondition(video.playingItemID(on: "first") == movie.id && video.playingItemID(on: "second") == secondVideo.id)
        precondition(service.protectedIDs(in: [movie, secondVideo]) == [movie.id, secondVideo.id])
        try await service.apply(a, to: nil, fit: .fit, origin: .manual, in: context)
        try await service.undo(in: context)
        precondition(video.playingItemID(on: "first") == movie.id && video.playingItemID(on: "second") == secondVideo.id)
        precondition(video.isManuallyPaused && video.playback?.assignment(on: "second")?.fit == .fill)
        try await service.apply(secondVideo, to: "first", fit: .fit, origin: .manual, in: context)
        try await service.undo(in: context)
        precondition(video.playingItemID(on: "first") == movie.id && video.playingItemID(on: "second") == secondVideo.id)
        video.stopAll()
        try await checkRemoval(root: root, changes: service, context: context, access: access, sample: a)
        print("换图检查通过：逐屏记录、部分失败、随机去重、外部变化、图像和视频撤销、安全移除与回滚")
    }

    /// 确认时重新校验占用、共享文件和路径边界，模拟第二个文件移动失败后恢复第一个文件。
    private static func checkRemoval(root: URL, changes: WallpaperChanges, context: ModelContext,
                                     access: MemoryDesktopAccess, sample: MediaItem) async throws {
        let folder = root.appending(path: "MediaLibrary")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "one.png")
        let another = folder.appending(path: "two.png")
        let link = folder.appending(path: "link.png")
        try fm.copyItem(at: sample.fileURL, to: file)
        try fm.copyItem(at: sample.fileURL, to: another)
        try fm.createSymbolicLink(at: link, withDestinationURL: sample.fileURL)
        let one = MediaItem(type: .image, fileURL: file)
        let two = MediaItem(type: .image, fileURL: another)
        let alias = MediaItem(type: .image, fileURL: link)
        let duplicate = MediaItem(type: .image, fileURL: file)
        let album = Album(name: "检查", items: [one, two])
        let history = History(media: one, screenID: "first", result: "手动设置")
        for item in [one, two, alias, duplicate] { context.insert(item) }
        context.insert(album)
        context.insert(history)
        try context.save()
        var attempts = 0
        var service = MediaRemoval(directory: folder, changes: changes) { url in
            attempts += 1
            if attempts == 2 { throw CocoaError(.fileWriteNoPermission) }
            let target = root.appending(path: "moved-\(url.lastPathComponent)")
            try fm.moveItem(at: url, to: target)
            return target
        }
        for item in [sample, alias, one] {
            let plan = try service.plan([item.id], in: context)
            precondition(!plan.canTrash)
        }
        let records = try service.plan([duplicate.id, alias.id], in: context)
        try service.perform(records, trash: false, in: context)
        precondition(fm.fileExists(atPath: file.path) && fm.fileExists(atPath: link.path))
        let pending = try service.plan([one.id, two.id], in: context)
        precondition(pending.canTrash)
        let current = access.images["first"]!
        access.images["first"] = DesktopImageSource(url: file, options: current.options)
        do {
            try service.perform(pending, trash: true, in: context)
            preconditionFailure("弹窗期间已使用的素材必须受保护")
        } catch MediaRemoval.Failure.inUse {}
        access.images["first"] = current
        do {
            try service.perform(pending, trash: true, in: context)
            preconditionFailure("模拟第二次移动失败")
        } catch {}
        precondition(attempts == 2 && fm.fileExists(atPath: file.path) && fm.fileExists(atPath: another.path))
        let checked = try service.plan(pending.ids, in: context)
        precondition(checked.canTrash && history.media?.id == one.id)
        service.moveToTrash = { url in
            let moved = root.appending(path: "moved-\(url.lastPathComponent)")
            try fm.moveItem(at: url, to: moved)
            return moved
        }
        try service.perform(checked, trash: true, in: context)
        precondition(!fm.fileExists(atPath: file.path) && !fm.fileExists(atPath: another.path))
        precondition(history.media == nil && album.items.isEmpty, "应解除相册和历史对已移除记录的引用")
        let reopened = ModelContext(context.container)
        let savedAlbums = try reopened.fetch(FetchDescriptor<Album>())
        let savedHistory = try reopened.fetch(FetchDescriptor<History>())
        precondition(savedAlbums.first?.items.isEmpty == true && savedHistory.contains { $0.id == history.id && $0.media == nil })
    }
}
