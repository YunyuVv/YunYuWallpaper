import SwiftUI
@testable import wallpaper

/// 只读本机样图，在测试目录模拟大量缓存条目，不访问线上接口或正式素材库。
enum YunYuPreviewChecks {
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
