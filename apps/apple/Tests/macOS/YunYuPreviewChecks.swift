import AVFoundation
import CryptoKit
import SwiftUI
import SwiftData
@testable import wallpaper

/// 默认用本机样图和独立测试目录，显式开启联网检查时才拉取在线预览。
enum YunYuPreviewChecks {
    /// 核对离线文件优先、预览片隔离、非法地址、快速取消和播完释放，文件只保存在临时目录中。
    static func playback(root: URL, service: YunYuCatalogService, context: ModelContext) async throws {
        let bytes = try Data(contentsOf: root.appending(path: "fixture.mov"))
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let directory = root.appending(path: "YunYu/" + hash)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "sample.mov")
        try bytes.write(to: file)
        let asset = YunYuAsset(role: "video", variant: "original", url: file, mimeType: "video/quicktime",
                               width: 640, height: 360, sizeBytes: Int64(bytes.count), sha256: hash, durationMs: 2000, frameRate: 12)
        let clip = YunYuAsset(role: "video_preview", variant: "small", url: file, mimeType: "video/mp4",
                              width: 320, height: 180, sizeBytes: 10, sha256: "preview", durationMs: 1000, frameRate: 12)
        let detail = YunYuDetail(id: "movie", title: "测试视频", attribution: nil, description: nil, assets: [clip, asset])
        precondition(detail.versions.count == 1 && detail.videoSource(for: asset)?.id == clip.id)
        precondition(detail.videoSource(for: clip) == nil)
        precondition(detail.videoSource(for: asset, original: true)?.id == asset.id)
        precondition(detail.hoverClip == nil, "指向原片的预览不能自动播放")
        let remote = YunYuAsset(role: "video_preview", variant: "p720", url: URL(string: "https://example.invalid/clip.mp4")!,
            mimeType: "video/mp4", width: 1280, height: 720, sizeBytes: 760000, sha256: "small", durationMs: 6000, frameRate: 24)
        let short = YunYuDetail(id: "short", title: "短片", attribution: nil, description: nil, assets: [asset, remote])
        precondition(short.hoverClip?.id == remote.id)
        let legacy = YunYuDetail(id: "legacy", title: "原片", attribution: nil, description: nil, assets: [asset])
        precondition(legacy.hoverClip == nil && legacy.videoSource(for: asset)?.id == asset.id)
        let changed = YunYuAsset(role: "video", variant: "original", url: file, mimeType: "video/quicktime",
                                 width: 640, height: 360, sizeBytes: asset.sizeBytes, sha256: "other", durationMs: nil, frameRate: nil)
        precondition(detail.videoSource(for: changed) == nil)
        let preview = YunYuVideoPreview()
        precondition(preview.player == nil && preview.phase == .idle)
        preview.play(detail: detail, asset: asset, localFile: nil, service: service)
        try await waitFor(preview, phase: .failed)
        precondition(preview.player == nil, "线上清单不能直接打开 file 地址")
        let item = MediaItem(type: .video, fileURL: file, sizeBytes: asset.sizeBytes)
        context.insert(item)
        try context.save()
        let transfer = YunYuTransfer()
        await transfer.inspect(asset, service: service, context: context)
        precondition(transfer.imported && transfer.localFile == file)
        preview.play(detail: detail, asset: asset, localFile: transfer.localFile, service: service)
        preview.stop()
        try await Task.sleep(for: .milliseconds(80))
        precondition(preview.phase == .idle && preview.player == nil)
        preview.play(detail: detail, asset: asset, localFile: transfer.localFile, service: service)
        try await exercise(preview)
        try await waitFor(preview, phase: .ended)
        precondition(preview.player == nil)
        // 复用同一个已校验的临时视频，只有设置操作可触发桌面回调。
        let work = YunYuWork(id: detail.id, title: detail.title, categoryName: "本地测试",
                             thumbnailUrl: file, hasImage: false, hasVideo: true)
        var applied: [UUID] = []
        for intent in [YunYuTransfer.Intent.save, .apply] {
            transfer.start(intent)
            guard let request = transfer.request else { throw YunYuError.unavailable }
            await transfer.run(request, asset: asset, work: work, service: service,
                               context: context, directory: root) { applied.append($0.id) }
            precondition(transfer.failure == nil && transfer.localFile == file)
            precondition(applied == (intent == .apply ? [item.id] : []))
        }
        if !ProcessInfo.processInfo.isLowPowerModeEnabled {
            let hover = HoverPlayback()
            let first = UUID(), second = UUID()
            let before = Task { await hover.run(first, item: item, work: nil, service: nil) }
            try await Task.sleep(for: .milliseconds(150))
            precondition(hover.preview.player == nil && hover.owner == first)
            let after = Task { await hover.run(second, item: item, work: nil, service: nil) }
            try await waitFor(hover.preview, phase: .playing)
            hover.stop(first)
            precondition(hover.owner == second && hover.preview.player?.isMuted == true)
            hover.stop(second)
            precondition(hover.owner == nil && hover.preview.player == nil)
            before.cancel()
            after.cancel()
            await before.value
            await after.value
        }
        precondition(item.catalogKey == service.source + "|" + work.id)
        let copy = MediaItem(type: .image, fileURL: file)
        try DesktopFavorites.toggle(work, source: service.source, context: context)
        try DesktopFavorites.link(copy, source: service.source, work: work, context: context)
        context.insert(copy)
        try context.save()
        precondition(item.isFavorite && copy.isFavorite && DesktopFavorites.distinct([item, copy]).count == 1)
        try DesktopFavorites.set([copy], value: false, context: context)
        let count = try context.fetchCount(FetchDescriptor<YunYuFavorite>())
        precondition(!item.isFavorite && !copy.isFavorite && count == 0)
        try DesktopFavorites.set([copy, item], value: true, context: context)
        try DesktopFavorites.set([item], value: true, context: context)
        let restored = try context.fetch(FetchDescriptor<YunYuFavorite>())
        precondition(item.isFavorite && copy.isFavorite && restored.count == 1)
        precondition(restored.first?.key == item.catalogKey && restored.first?.work.thumbnailUrl == work.thumbnailUrl)
        try DesktopFavorites.toggle(work, source: service.source, context: context)
        precondition(!item.isFavorite && !copy.isFavorite)
        // 旧记录只有作品键，其他服务器的同名作品不能补齐。再次看到同源作品后修复所有版本。
        item.catalogMetadata = nil
        copy.catalogMetadata = nil
        try DesktopFavorites.set([copy], value: true, context: context)
        try DesktopFavorites.repair(work, source: "unrelated", context: context)
        let unrelated = try context.fetchCount(FetchDescriptor<YunYuFavorite>())
        precondition(unrelated == 0)
        try DesktopFavorites.repair(work, source: service.source, context: context)
        let repaired = try context.fetch(FetchDescriptor<YunYuFavorite>())
        precondition(repaired.count == 1 && repaired.first?.key == copy.catalogKey && item.catalogMetadata != nil)
        try DesktopFavorites.set([copy], value: false, context: context)
        context.delete(copy)
        context.delete(item)
        try context.save()
        print("悬停延时与抢占、原片隔离、本机多版本收藏联动通过")
        print("视频预览片隔离、地址检查、本地复用、首帧、取消、暂停、恢复、结束释放和设置回调通过")
    }

    /// 检查时间实际推进及暂停后复用同一个播放器，确保整个预览过程静音且不阻止休眠。
    private static func exercise(_ preview: YunYuVideoPreview) async throws {
        let start = ContinuousClock.now
        let host = NSHostingView(rootView: YunYuVideoLayer(preview: preview, fit: .fit).frame(width: 480, height: 270))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 270),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await waitFor(preview, phase: .playing)
        guard let player = preview.player else { throw YunYuError.unsupported }
        precondition(player.isMuted && !player.preventsDisplaySleepDuringVideoPlayback)
        guard let surface = videoSurface(in: host) else { throw YunYuError.unsupported }
        let deadline = ContinuousClock.now + .seconds(6)
        while !surface.video.isReadyForDisplay || player.currentTime().seconds <= 0 {
            guard ContinuousClock.now < deadline, preview.player === player else { throw YunYuError.unavailable }
            try await Task.sleep(for: .milliseconds(30))
        }
        precondition(surface.video.player === player && surface.bounds.width > 0 && surface.bounds.height > 0)
        print("视频首帧就绪，等待", start.duration(to: .now))
        preview.togglePause()
        precondition(preview.phase == .paused && player.rate == 0)
        if let asset = player.currentItem?.asset as? AVURLAsset, asset.url.isFileURL {
            precondition(preview.duration > 1)
            preview.seek(to: 0.75)
            let seekLimit = ContinuousClock.now + .seconds(3)
            while abs(player.currentTime().seconds - 0.75) > 0.1 {
                guard ContinuousClock.now < seekLimit else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(25))
            }
            precondition(preview.phase == .paused && player.rate == 0)
            preview.repeats = true
            preview.seek(to: preview.duration - 0.25)
            preview.togglePause()
            let loopLimit = ContinuousClock.now + .seconds(4)
            while player.currentTime().seconds > 0.6 || player.currentTime().seconds < 0.05 {
                guard ContinuousClock.now < loopLimit, preview.player === player else { throw URLError(.timedOut) }
                try await Task.sleep(for: .milliseconds(25))
            }
            precondition(preview.player === player && player.rate > 0)
            preview.repeats = false
            return
        }
        preview.togglePause()
        try await waitFor(preview, phase: .playing)
        precondition(player === preview.player)
    }

    /// 仅检查本次测试创建的离屏播放器图层，确保有可见尺寸且首帧已经解码。
    private static func videoSurface(in view: NSView) -> YunYuVideoLayer.Surface? {
        if let surface = view as? YunYuVideoLayer.Surface { return surface }
        for child in view.subviews {
            if let surface = videoSurface(in: child) { return surface }
        }
        return nil
    }

    /// 使用有上限的异步等待，播放失败立即退出，不记录服务端临时地址。
    private static func waitFor(_ preview: YunYuVideoPreview, phase: YunYuVideoPreview.Phase) async throws {
        let deadline = ContinuousClock.now + .seconds(100)
        while preview.phase != phase {
            if preview.phase == .failed { throw YunYuError.unsupported }
            if ContinuousClock.now >= deadline { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    /// 显式选择联网检查后才分段读取一件真实作品。对照前后库记录，预览不能隐式导入视频。
    static func onlineVideo(service: YunYuCatalogService, snapshots: GallerySnapshots) async throws {
        let context = snapshots.container.mainContext
        let count = try context.fetchCount(FetchDescriptor<MediaItem>())
        let works = try await service.list().items
        guard let work = works.first(where: \.hasVideo) else { throw YunYuError.withdrawn }
        let detail = try await service.detail(for: work)
        guard let asset = detail.versions.first(where: \.isVideo) else { throw YunYuError.unsupported }
        let preview = YunYuVideoPreview()
        defer { preview.stop() }
        preview.play(detail: detail, asset: asset, localFile: nil, service: service)
        try await exercise(preview)
        let player = preview.player
        preview.stop()
        precondition(player?.currentItem == nil && preview.player == nil)
        let after = try context.fetchCount(FetchDescriptor<MediaItem>())
        precondition(count == after)
        print("在线动态预览实播、暂停、恢复、无入库和手动停止通过")
        let page = YunYuDetailView(selection: YunYuPreview(work, in: works), service: service,
                                   onApply: { _ in preconditionFailure() }, desktop: true, preferVideo: true)
        try await snapshots.save(page, name: "video-desktop", width: 950, height: 590, dark: true, delay: 3500)
        let original = YunYuDetailView(selection: YunYuPreview(work, in: works), service: service,
                                       onApply: { _ in preconditionFailure() }, preferVideo: true)
        try await snapshots.save(original, name: "video-preview", width: 1040, height: 585, dark: true, delay: 1800)
        try await snapshots.save(original, name: "video-narrow", width: 400, height: 350, dark: true, delay: 1800)
    }


    /// 由公开接口格式构造隔离缓存，不触发真实网络下载或设置系统壁纸。
    static func discovery(root: URL, images: [URL], snapshots: GallerySnapshots) async throws {
        let base = URL(string: "http://127.0.0.1:1")!
        let disk = YunYuDiskCache(root: root.appending(path: "discovery"))
        let token = await disk.revision
        let service = YunYuCatalogService(base: base, cache: disk)
        var works: [[String: Any]] = []
        for (index, file) in images.enumerated() {
            let url = base.appending(component: "today-\(index).png")
            await disk.store(try Data(contentsOf: file), for: url, revision: token)
            await disk.store(url.dataRepresentation, for: url.appending(component: "yunyu-poster-url"), revision: token)
            works.append(["id": "today-\(index)", "title": file.deletingPathExtension().lastPathComponent,
                          "category_name": "自然风景", "thumbnail_url": url.absoluteString,
                          "has_image": index != 1, "has_video": index == 1 || index == 2])
        }
        var sampleWork = works[0]
        sampleWork["id"] = "test-only"
        sampleWork["title"] = "示例图，勿上架"
        works.insert(sampleWork, at: 2)
        let empty: [String: Any] = ["items": []]
        let body: [String: Any] = ["featured": [works[0], works[1]], "latest": ["items": works],
                                   "categories": empty, "collections": empty]
        let address = URL(string: "api/v1/home?target=desktop", relativeTo: base)!.absoluteURL
        await disk.store(try JSONSerialization.data(withJSONObject: body), for: address, revision: token)
        let home = try await service.home()
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.startOfDay(for: .now)
        let localMovie = MediaItem(type: .video, fileURL: root.appending(path: "local.mov"))
        let allVideos = DiscoverySelection.onlineVideos(home, local: [localMovie], source: service.source)
        precondition(allVideos.count == 2 && allVideos.allSatisfy(\.hasVideo))
        localMovie.catalogKey = service.source + "|" + allVideos[0].id
        let remaining = DiscoverySelection.onlineVideos(home, local: [localMovie], source: service.source)
        precondition(remaining.map(\.id) == [allVideos[1].id])
        precondition(DiscoverySelection.onlineVideos(home, local: [localMovie], source: "other").count == 2)
        let interest = YunYuFavorite(work: home.featured[0], source: service.source)
        let personalized = DiscoverySelection.recommendations(home, items: [], favorites: [interest],
                                                             source: service.source, hour: 19)
        precondition(!personalized.isEmpty && !personalized.contains { $0.id == interest.slug || $0.id == "test-only" })
        precondition(DiscoverySelection.recommendations(home, items: [], favorites: [interest],
                                                       source: "other", hour: 9).first?.categoryName == "自然风景")
        precondition(DiscoverySelection.atmosphere(6).contains("雾") && DiscoverySelection.atmosphere(23).contains("月"))
        let choices = DiscoverySelection.daily(home, day: day, calendar: calendar)
        let tomorrow = DiscoverySelection.daily(home, day: calendar.date(byAdding: .day, value: 1, to: day)!, calendar: calendar)
        precondition(choices.count == 6 && Set(choices.map(\.id)).count == 6)
        precondition(!choices.contains { $0.id == "test-only" })
        precondition(choices[1].id == tomorrow[0].id)
        precondition(Set(choices.prefix(2).map(\.id)) == Set(home.featured.map(\.id)))
        precondition(choices.map(\.id) == DiscoverySelection.daily(home, day: day.addingTimeInterval(600), calendar: calendar).map(\.id))
        precondition(DiscoverySelection.selected(in: choices, id: nil, local: true, offline: false) == nil)
        precondition(DiscoverySelection.selected(in: choices, id: nil, local: false, offline: true) == nil)
        precondition(DiscoverySelection.selected(in: choices, id: choices[2].id, local: false, offline: false)?.id == choices[2].id)
        let a = DesktopSummary(id: "a", name: "内建显示屏", resolution: "1920 × 1080", itemID: UUID())
        let b = DesktopSummary(id: "b", name: "外接显示器", resolution: "2560 × 1440", itemID: UUID())
        precondition(DiscoverySelection.current([a, b], target: "all") == nil)
        precondition(DiscoverySelection.current([a, b], target: "a") == a.itemID)
        precondition(DiscoverySelection.current([a, b], target: "offline") == nil)
        let target = YunYuDisplayTarget()
        let request = DiscoveryDownload(work: choices[0], target: target)
        request.transfer.cancel()
        try await request.run(service: service, context: snapshots.container.mainContext, target: target) { _ in
            preconditionFailure("取消的下载不能应用壁纸")
        }
        let sample = try checkSample(root: root, snapshots: snapshots)
        let page = DiscoverView(service: service, target: target, displays: [a, b], items: [sample], busy: false,
                                onImport: {}, onBrowse: { _, _ in }, onApply: { _ in preconditionFailure() },
                                onPreview: { _ in })
        try await snapshots.save(page, name: "daily", width: 1200, height: 760, dark: false)
        try await snapshots.save(page, name: "daily-narrow", width: 510, height: 410, dark: true)
        print("每日精选去重与跨日、断网回退、目标屏幕、取消和内置壁纸按需入库通过")
    }

    /// 将内置样图只保存在测试目录，验证重复提交不会复制第二份或覆盖同名用户文件。
    private static func checkSample(root: URL, snapshots: GallerySnapshots) throws -> MediaItem {
        guard let sample = DiscoverySample.preview() else { throw CocoaError(.fileNoSuchFile) }
        let context = snapshots.container.mainContext
        let path = root.appending(path: "sample")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        let conflict = path.appending(component: DiscoverySample.title + ".jpg")
        try Data([42]).write(to: conflict)
        precondition(sample.modelContext == nil && sample.discoveryTitle == DiscoverySample.title)
        try DiscoverySample.retain(sample, in: context, directory: path)
        let saved = sample.fileURL
        try DiscoverySample.retain(sample, in: context, directory: path)
        let original = try Data(contentsOf: conflict)
        precondition(saved == sample.fileURL && original == Data([42]) && sample.modelContext != nil)
        let other = MediaItem(type: .image, fileURL: path.appending(component: "夏日-3840x2160-循环.png"))
        precondition(other.discoveryTitle == "夏日")
        return sample
    }

    /// 用两页混合目录验证视频跨页查找、双版本筛选、预览顺序以及窄窗布局。
    static func media(root: URL, images: [URL], snapshots: GallerySnapshots) async throws {
        let base = URL(string: "http://127.0.0.1:1")!
        let cache = YunYuDiskCache(root: root.appending(path: "media"))
        let token = await cache.revision
        let service = YunYuCatalogService(base: base, cache: cache)
        let store = YunYuCatalogStore()
        let list = "api/v1/wallpapers?target=desktop&limit=24"
        let directory = URL(string: "api/v1/categories?target=desktop&limit=24", relativeTo: base)!.absoluteURL
        await cache.store(Data(#"{"items":[]}"#.utf8), for: directory, revision: token)
        var works: [[String: Any]] = []
        for (index, image) in images.prefix(3).enumerated() {
            let url = base.appending(component: "media-\(index).png")
            await cache.store(try Data(contentsOf: image), for: url, revision: token)
            works.append(["id": "work-\(index)", "title": image.deletingPathExtension().lastPathComponent,
                          "category_name": "风景", "thumbnail_url": url.absoluteString,
                          "has_image": index != 1, "has_video": index != 0])
        }
        let first = try JSONSerialization.data(withJSONObject: ["items": [works[0]], "next_cursor": "next"])
        let second = try JSONSerialization.data(withJSONObject: ["items": [works[1], works[2]]])
        await cache.store(first, for: URL(string: list, relativeTo: base)!.absoluteURL, revision: token)
        await cache.store(second, for: URL(string: list + "&cursor=next", relativeTo: base)!.absoluteURL, revision: token)
        store.show(.library)
        let dynamic = YunYuGalleryContent(store: store, service: service, onApply: { _ in }, mediaType: .video)
        try await snapshots.save(dynamic, name: "yunyu-media-video", width: 420, height: 460, dark: true, delay: 1200)
        precondition(store.failure == nil && !store.canLoadMore && store.items.count == 3, "动态壁纸应继续查找下一页")
        let videos = store.items.filter { $0.matches(.video) }
        let stills = store.items.filter { $0.matches(.image) }
        precondition(videos.map(\.id) == ["work-1", "work-2"] && stills.map(\.id) == ["work-0", "work-2"])
        var preview = YunYuPreview(videos[1], in: videos)
        preview.move(1, busy: false)
        precondition(preview.current.id == "work-1")
        let all = YunYuGalleryContent(store: store, service: service, onApply: { _ in })
        try await snapshots.save(all, name: "yunyu-media-all", width: 960, height: 500, dark: false)
        print("图片、动态、双版本作品、跨页匹配与预览顺序检查通过")
    }

    /// 先让本地不可用地址返回失败，再向独立缓存写入正常结果，验证原条件和游标下可继续浏览。
    static func retry(root: URL, image: URL, snapshots: GallerySnapshots) async throws {
        let base = URL(string: "http://127.0.0.1:1")!
        let cache = YunYuDiskCache(root: root.appending(path: "retry"))
        let service = YunYuCatalogService(base: base, cache: cache)
        let store = YunYuCatalogStore()
        let token = await cache.revision
        let directory = URL(string: "api/v1/categories?target=desktop&limit=24", relativeTo: base)!.absoluteURL
        let first = URL(string: "api/v1/wallpapers?target=desktop&limit=24&q=sea", relativeTo: base)!.absoluteURL
        let second = URL(string: "api/v1/wallpapers?target=desktop&limit=24&cursor=more&q=sea", relativeTo: base)!.absoluteURL
        /// 使用真实字段名走服务端解码路径，不把在线资源写入素材库。
        func page(_ id: String, cursor: String) -> Data {
            Data("""
            {"items":[{"id":"\(id)","title":"\(id)","category_name":"海","thumbnail_url":"http://127.0.0.1:1/cover.png","has_image":true,"has_video":false}],"next_cursor":\(cursor)}
            """.utf8)
        }
        await cache.store(page("one", cursor: #""more""#), for: first, revision: token)
        store.search("sea")
        await store.load(service)
        precondition(store.failure != nil && store.canLoadMore && store.items.map(\.id) == ["one"])
        // 作品请求完成后目录才失败。重试不能再读已变化的作品页或跳过下一页。
        await cache.store(page("replacement", cursor: "null"), for: first, revision: token)
        await cache.store(Data(#"{"items":[]}"#.utf8), for: directory, revision: token)
        store.retry()
        precondition(store.items.map(\.id) == ["one"] && store.cursor == "more")
        await store.load(service)
        precondition(store.items.map(\.id) == ["one"] && store.canLoadMore && store.failure == nil)
        store.more()
        await store.load(service)
        precondition(store.failure != nil && store.items.map(\.id) == ["one"] && store.cursor == "more")
        await cache.store(page("two", cursor: "null"), for: second, revision: token)
        store.retry()
        await store.load(service)
        precondition(store.failure == nil && store.filter.term == "sea" && !store.canLoadMore)
        precondition(store.items.map(\.id) == ["one", "two"])
        let url = store.items[0].thumbnailUrl
        let key = "yunyu|" + url.absoluteString
        let sample = RetryArtwork(url: url, service: service, cache: cache, bytes: try Data(contentsOf: image))
        try await snapshots.save(sample, name: "retry-cover", width: 320, height: 200, dark: false, delay: 1400)
        precondition(ThumbnailCache.shared.image(forKey: key) != nil, "同一地址的封面未恢复")
        print("分类与翻页失败保留搜索条件和已加载内容，重试续页与同址封面恢复通过")
    }

    /// 保持视图与图片地址不变，等待首次加载失败后模拟用户手动重试。
    private struct RetryArtwork: View {
        let url: URL
        let service: YunYuCatalogService
        let cache: YunYuDiskCache
        let bytes: Data
        @State private var retry = 0

        var body: some View {
            YunYuArtwork(url: url, service: service)
                .environment(\.yunYuArtworkRetry, retry)
                .task {
                    do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                    precondition(ThumbnailCache.shared.image(forKey: "yunyu|" + url.absoluteString) == nil)
                    await cache.store(bytes, for: url, revision: cache.revision)
                    retry += 1
                }
        }
    }

    /// 限制样本大小和数量，以真实图片覆盖精选布局、滚动复用和离线预览。
    static func run(folder: String, root: URL, snapshots: GallerySnapshots) async throws {
        let directory = URL(filePath: folder, directoryHint: .isDirectory).standardizedFileURL
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys),
                                                         options: [.skipsHiddenFiles]) else { throw CocoaError(.fileReadUnknown) }
        let samples = files.compactMap { item -> URL? in
            guard let url = item as? URL, url.pathExtension.lowercased() == "png",
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink != true, let size = info.fileSize, size <= 5_000_000 else { return nil }
            return url
        }.sorted { $0.path < $1.path }
        guard samples.count >= 12 else { throw YunYuError.invalidFile }
        let base = URL(string: "http://127.0.0.1:1")!
        let disk = YunYuDiskCache(root: root.appending(path: "preview-samples"))
        let service = YunYuCatalogService(base: base, cache: disk)
        let token = await disk.revision
        var works: [YunYuWork] = []
        for (index, file) in samples.prefix(36).enumerated() {
            let url = base.appending(component: "sample-\(index).png")
            await disk.store(try Data(contentsOf: file), for: url, revision: token)
            await disk.store(url.dataRepresentation, for: url.appending(component: "yunyu-poster-url"), revision: token)
            let path = file.pathComponents.dropFirst(directory.pathComponents.count)
            let category = path.count >= 3 ? path.first! : "样图"
            let title = path.count >= 3 ? path.dropFirst().first! : file.deletingPathExtension().lastPathComponent
            works.append(YunYuWork(id: "sample-\(index)", title: title, categoryName: category,
                                   thumbnailUrl: url, hasImage: true, hasVideo: false))
        }
        // 将不同系列交错展示，便于从快照辨认网格与缩略图次序。
        let order = works.indices.sorted { ($0 % 4, $0) < ($1 % 4, $1) }
        works = order.map { works[$0] }
        let featured = (0..<4).map { works[$0 * 2] }
        let empty = YunYuDirectory(items: [], nextCursor: nil)
        let home = YunYuHome(featured: featured, latest: YunYuPage(items: works, nextCursor: nil),
                             categories: empty, collections: empty)
        let page = ScrollView {
            LazyVStack(spacing: 18) {
                YunYuRecommendations(page: home, service: service, width: 948, height: 720,
                                     open: { _ in }, navigate: { _, _ in })
            }.padding(26)
        }
        try await snapshots.save(page, name: "yunyu-featured", width: 1000, height: 720, dark: false, delay: 1100)
        let scroll = SampleGrid(works: works, service: service)
        try await snapshots.save(scroll, name: "yunyu-scroll", width: 940, height: 550, dark: true, delay: 2400)
        let cache = ThumbnailCache.shared
        let last = works[works.count - 1]
        precondition(cache.image(forKey: "yunyu|" + last.thumbnailUrl.absoluteString) != nil, "未滚动到最后一行")
        precondition(cache.estimatedSizeBytes() <= 32 * 1024 * 1024, "缩略图超过共享缓存预算")
        let preview = YunYuDetailView(selection: YunYuPreview(last, in: works), service: service,
                                      onApply: { _ in preconditionFailure() })
        try await snapshots.save(preview, name: "yunyu-offline", width: 800, height: 450, dark: true)
        let desktop = YunYuDetailView(selection: YunYuPreview(last, in: works), service: service,
                                      onApply: { _ in preconditionFailure() }, desktop: true)
        try await snapshots.save(desktop, name: "yunyu-desktop-small", width: 430, height: 415, dark: true)
        try await snapshots.save(desktop, name: "yunyu-desktop", width: 1000, height: 650, dark: true)
        // 用用户指定的样图验证首页全宽构图，保持内存模型和正式素材库隔离。
        let context = snapshots.container.mainContext
        let local = samples.prefix(6).enumerated().map { index, file in
            MediaItem(type: .image, fileURL: file, createdAt: Date(timeIntervalSince1970: Double(200 - index)))
        }
        for item in local { context.insert(item) }
        try context.save()
        CurrentWallpaperStore.shared.setCurrent(item: local[0])
        try await snapshots.save(ContentView(service: service), name: "discover-samples", width: 1200, height: 760, dark: false)
        CurrentWallpaperStore.shared.setCurrent(item: local[3])
        try await snapshots.save(ContentView(service: service), name: "discover-samples-dark", width: 1200, height: 760, dark: true)
        let selection = GalleryPreview(item: local[0], in: local, desktop: true)!
        let viewer = MediaDetailView(selection: selection, target: YunYuDisplayTarget(), isSettingWallpaper: .constant(false),
                                     onApply: { _ in preconditionFailure() })
        try await snapshots.save(viewer, name: "desktop-samples", width: 1040, height: 650, dark: true)
        print("离线样图 \(works.count) 张，滚动至末行，共享缩略图缓存 \(cache.estimatedSizeBytes()) 字节")
    }

    /// 按行跨越可视区域，验证离开屏幕的任务不会阻止最后一行加载。
    private struct SampleGrid: View {
        let works: [YunYuWork]
        let service: YunYuCatalogService

        var body: some View {
            ScrollViewReader { reader in
                ScrollView {
                    YunYuWorkGrid(works: works, service: service, width: 900, open: { _ in }).padding(20)
                }
                .task {
                    for index in stride(from: 0, to: works.count, by: 6) {
                        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                        reader.scrollTo(works[index].id, anchor: .top)
                    }
                    reader.scrollTo(works[works.count - 1].id, anchor: .bottom)
                }
            }
        }
    }
}
