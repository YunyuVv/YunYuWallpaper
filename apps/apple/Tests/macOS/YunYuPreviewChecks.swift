import SwiftUI
import SwiftData
@testable import wallpaper

/// 只读本机样图，在测试目录模拟大量缓存条目，不访问线上接口或正式素材库。
enum YunYuPreviewChecks {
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
        try await snapshots.save(ContentView(), name: "discover-samples", width: 1200, height: 760, dark: false)
        CurrentWallpaperStore.shared.setCurrent(item: local[3])
        try await snapshots.save(ContentView(), name: "discover-samples-dark", width: 1200, height: 760, dark: true)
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
