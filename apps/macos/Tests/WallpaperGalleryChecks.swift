import AppKit
import SwiftData
import SwiftUI
@testable import wallpaper

// WallpaperGalleryChecks：以独立偏好和内存模型渲染真实页面，不启动正式应用服务。
@main
struct WallpaperGalleryChecks {
    // main：建立空库、静态画廊及预览场景，输出宽窄、深浅主题快照。
    static func main() async throws {
        _ = NSApplication.shared
        let domain = "gallery.check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        defaults.set(false, forKey: "autoCheckUpdates")
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let destination = URL(fileURLWithPath: CommandLine.arguments[2])
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let schema = Schema([MediaItem.self, Album.self, Rule.self, ScreenProfile.self, History.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let snapshots = GallerySnapshots(container: container, defaults: defaults, destination: destination)
        try await snapshots.save(ContentView(), name: "welcome", width: 1180, height: 760, dark: false)
        var items: [MediaItem] = []
        for (index, title) in ["日暮群山", "潮汐", "沙海", "暮色", "风起", "黄昏", "余晖", "远洋"].enumerated() {
            let colors: [DiscoveryLandscape.Palette] = [.sunset, .ocean, .desert]
            let scene = DiscoveryLandscape(palette: colors[index % colors.count]).frame(width: 1280, height: 800)
            let bitmap = NSBitmapImageRep(cgImage: ImageRenderer(content: scene).cgImage!)
            let url = root.appendingPathComponent(title + ".png")
            try bitmap.representation(using: .png, properties: [:])!.write(to: url)
            let item = MediaItem(type: .image, fileURL: url, createdAt: Date(timeIntervalSince1970: Double(100 - index)),
                                 width: 1280, height: 800, isFavorite: index % 2 == 1)
            container.mainContext.insert(item)
            items.append(item)
        }
        try container.mainContext.save()
        CurrentWallpaperStore.shared.setCurrent(item: items[0])
        defer { CurrentWallpaperStore.shared.clear() }
        try await snapshots.save(ContentView(), name: "discover", width: 1200, height: 760, dark: true)
        try await snapshots.save(ContentView(), name: "narrow", width: 720, height: 670, dark: false)
        let selected = items[1]
        selected.tags = "湖泊,蓝色"
        precondition(items.filter { $0.matchesGallerySearch("湖泊") }.map(\.id) == [selected.id])
        precondition(selected.matchesGallerySearch("潮汐") && !selected.matchesGallerySearch("沙海"))
        let favorites = items.filter(\.isFavorite)
        precondition(GalleryPreview(item: items[0], in: favorites) == nil)
        let preview = GalleryPreview(item: selected, in: favorites)!
        precondition(preview.items.count == 4 && preview.index == 0)
        let library = LibraryView(selectionIDs: .constant([selected.id]), focusedItemID: .constant(selected.id),
                                  searchText: .constant(""), filterType: .constant(nil), showFavoritesOnly: .constant(false),
                                  favoritesPage: false, onImport: {}, onApply: { _ in }, onShowDetail: { _ in })
        try await snapshots.save(library, name: "library", width: 920, height: 580, dark: false)
        let viewer = MediaDetailView(selection: preview, fitMode: .constant(.fill), selectedScreenID: .constant("all"),
                                     isSettingWallpaper: .constant(false), onApply: { _ in })
        try await snapshots.save(viewer, name: "viewer", width: 1040, height: 650, dark: true)
        try await snapshots.save(viewer, name: "viewer-small", width: 600, height: 420, dark: false)
        let desktop = GalleryPreview(item: items[0], in: items, desktop: true)!
        let simulated = MediaDetailView(selection: desktop, fitMode: .constant(.fill), selectedScreenID: .constant("all"),
                                        isSettingWallpaper: .constant(false), onApply: { _ in })
        try await snapshots.save(simulated, name: "desktop", width: 1040, height: 650, dark: true, delay: 3300)

        // 用本地 URL 和预填数据验证在线页面布局，不接入真实密钥或网络。
        let bing = BingWallpaperStore()
        bing.isLoading = true
        bing.items = items.map {
            BingWallpaperItem(id: $0.id.uuidString, title: $0.fileURL.lastPathComponent, startDate: "20261228",
                              endDate: nil, url: $0.fileURL, urlBase: "", copyright: "", copyrightLink: nil,
                              market: "zh-CN", isWallpaper: true)
        }
        try await snapshots.save(BingWallpapersView(store: bing), name: "bing", width: 960, height: 610, dark: false)
        let pexels = PexelsWallpaperStore(defaults: defaults)
        pexels.isLoading = true
        pexels.apiKey = "offline-test"
        pexels.items = items.enumerated().map { i, item in
            PexelsMediaItem(id: item.id.uuidString, kind: i == 1 ? .video : .image, title: item.fileURL.lastPathComponent,
                            author: "", detailURL: item.fileURL, previewURL: item.fileURL, downloadURL: item.fileURL,
                            width: 1280, height: 800, duration: nil, sourceID: i, previewAspectRatio: nil)
        }
        try await snapshots.save(PexelsWallpapersView(store: pexels), name: "pexels", width: 620, height: 560, dark: false)
        print("离屏画廊检查完成，预览目录 \(destination.path)")
    }
}

// GallerySnapshots：离屏窗口按指定尺寸渲染，预览不写入应用目录。
private struct GallerySnapshots {
    let container: ModelContainer
    let defaults: UserDefaults
    let destination: URL

    // save：等待异步缩略图完成后以逻辑点尺寸导出，避免依赖实际显示器缩放。
    func save<V: View>(_ content: V, name: String, width: CGFloat, height: CGFloat, dark: Bool, delay: Int = 650) async throws {
        let size = CGSize(width: width, height: height)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let view = NSHostingView(rootView: content.modelContainer(container).defaultAppStorage(defaults)
            .environment(\.colorScheme, dark ? .dark : .light).frame(width: width, height: height)
            .background(dark ? Color(white: 0.12) : Color.white))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(delay))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width), pixelsHigh: Int(height),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: destination.appendingPathComponent(name + ".png"))
    }
}
