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
        let schema = Schema([MediaItem.self, YunYuFavorite.self, Album.self, Rule.self, ScreenProfile.self, History.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let snapshots = GallerySnapshots(container: container, defaults: defaults, destination: destination)
        let configuration = YunYuCatalogConfiguration(defaults: defaults, fallback: YunYuCatalogConfiguration.production)
        try YunYuCatalogChecks.configuration(configuration, defaults: defaults)
        let settings = YunYuCatalogSettingsSection(configuration: configuration,
            draft: .constant(configuration.service.source)).padding(24)
        try await snapshots.save(settings, name: "catalog-settings", width: 760, height: 200, dark: false)
        try await snapshots.save(settings, name: "catalog-settings-narrow", width: 360, height: 220, dark: true)
        try await StorageChecks.run(root: root) { service in
            let section = Form { StorageSettingsSection(manageMedia: {}, service: service) }.formStyle(.grouped)
            try await checkSettings(snapshots, catalog: configuration, storage: service)
            try await snapshots.save(section, name: "storage", width: 760, height: 410, dark: false)
            try await snapshots.save(section, name: "storage-narrow", width: 360, height: 410, dark: true)
        }
        // 无服务的本机地址和独立缓存，避免首页读取真实图库。
        let catalog = YunYuCatalogService(base: URL(string: "http://127.0.0.1:1")!,
                                         cache: YunYuDiskCache(root: root.appending(path: "FavoritesCache")))
        try await YunYuPreviewChecks.playback(root: root, service: catalog, context: container.mainContext)
        try await snapshots.save(ContentView(service: catalog), name: "welcome", width: 1180, height: 760, dark: false)
        let itemCount = try container.mainContext.fetchCount(FetchDescriptor<MediaItem>())
        precondition(itemCount == 0, "仅浏览内置壁纸不应写入素材库")
        /// 对照空库、筛选无结果与有收藏时的来源栏位置。
        func favoritesPage(search: String = "") -> LibraryView {
            LibraryView(selectionIDs: .constant([]), focusedItemID: .constant(nil), searchText: .constant(search),
                        category: .constant(.all), showFavoritesOnly: .constant(false), favoritesPage: true,
                        yunYuService: catalog, onImport: {}, onApply: { _ in }, onShowDetail: { _ in })
        }
        try await snapshots.save(favoritesPage(), name: "favorites-empty", width: 1008, height: 695, dark: false)
        try await snapshots.save(favoritesPage(), name: "favorites-empty-narrow", width: 420, height: 460, dark: true)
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
        precondition(ContentView.supportsDrop(items[0].fileURL))
        precondition(!ContentView.supportsDrop(root) && !ContentView.supportsDrop(URL(string: "https://example.org/image.png")!))
        let disconnected = YunYuDisplayTarget()
        disconnected.screenID = "offline"
        disconnected.refresh()
        precondition(disconnected.screen == nil && disconnected.pixelSizes.isEmpty && disconnected.screenID == "offline")
        CurrentWallpaperStore.shared.setCurrent(item: items[0])
        defer { CurrentWallpaperStore.shared.clear() }
        try await snapshots.save(ContentView(service: catalog), name: "discover", width: 1200, height: 760, dark: true)
        try await snapshots.save(ContentView(service: catalog), name: "narrow", width: 720, height: 670, dark: false)
        try await checkNavigation(snapshots, catalog: configuration, service: catalog)
        try await checkScrollLayout(snapshots, items: items, service: catalog)
        try await checkRotation(snapshots, items: items)
        let selected = items[1]
        selected.tags = "湖泊,蓝色"
        precondition(items.filter { $0.matchesGallerySearch("湖泊") }.map(\.id) == [selected.id])
        precondition(selected.matchesGallerySearch("潮汐") && !selected.matchesGallerySearch("沙海"))
        let favorites = items.filter(\.isFavorite)
        try await snapshots.save(favoritesPage(), name: "favorites-grid", width: 1008, height: 695, dark: false)
        try await snapshots.save(favoritesPage(search: "无匹配作品"), name: "favorites-no-results", width: 420, height: 460, dark: true)
        precondition(GalleryPreview(item: items[0], in: favorites) == nil)
        let preview = GalleryPreview(item: selected, in: favorites)!
        precondition(preview.items.count == 4 && preview.index == 0)
        try await checkLibrary(snapshots, items: items)
        let recent = WallpaperHistoryView(target: YunYuDisplayTarget(), busy: false,
                                          onPreview: { _ in }, onApply: { _, _ in })
        try await snapshots.save(recent, name: "history-empty", width: 420, height: 460, dark: true)
        for (index, item) in items.prefix(4).enumerated() {
            container.mainContext.insert(History(media: item, screenID: index == 1 ? "offline" : ScreenHelper.screenOptions().first?.id ?? "1",
                appliedAt: Date.now.addingTimeInterval(-Double(index * 44500)), result: index == 2 ? "自动切换" : "手动设置"))
        }
        try container.mainContext.save()
        try await snapshots.save(recent, name: "history", width: 780, height: 560, dark: false)
        try await snapshots.save(recent, name: "history-narrow", width: 400, height: 460, dark: true)
        let viewer = MediaDetailView(selection: preview, target: YunYuDisplayTarget(),
                                     isSettingWallpaper: .constant(false), onApply: { _ in })
        try await snapshots.save(viewer, name: "viewer", width: 1040, height: 650, dark: true)
        try await snapshots.save(viewer, name: "viewer-small", width: 600, height: 420, dark: false)
        let desktop = GalleryPreview(item: items[0], in: items, desktop: true)!
        let simulated = MediaDetailView(selection: desktop, target: YunYuDisplayTarget(),
                                        isSettingWallpaper: .constant(false), onApply: { _ in })
        try await snapshots.save(simulated, name: "desktop-controls", width: 1040, height: 650, dark: true)
        try await snapshots.save(simulated, name: "desktop-small", width: 600, height: 420, dark: true)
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
        try YunYuCatalogChecks.offline()
        try await YunYuPreviewChecks.discovery(root: root, images: items.map(\.fileURL), snapshots: snapshots)
        try await YunYuPreviewChecks.media(root: root, images: items.map(\.fileURL), snapshots: snapshots)
        try await YunYuPreviewChecks.retry(root: root, image: items[0].fileURL, snapshots: snapshots)
        try YunYuFavoriteChecks.persistence(root: root)
        try await YunYuFavoriteChecks.disk(root: root)
        if let address = ProcessInfo.processInfo.environment["YUNYU_CHECK_URL"] {
            let production = YunYuCatalogConfiguration.production
            guard let base = address == "production" ? production : YunYuCatalogService.endpoint(address),
                  base == production || ["localhost", "127.0.0.1"].contains(base.host) else { throw YunYuError.invalidAddress }
            try await YunYuFavoriteChecks.freshness(base: base, root: root)
            let service = YunYuCatalogService(base: base, cache: YunYuDiskCache(root: root.appending(path: "CatalogCache")))
            if ProcessInfo.processInfo.environment["YUNYU_CHECK_PREVIEW"] == "1" {
                try await YunYuPreviewChecks.onlineVideo(service: service, snapshots: snapshots)
            }
            let first = try await YunYuCatalogChecks.check(service: service, directory: root, context: container.mainContext,
                importFiles: ProcessInfo.processInfo.environment["YUNYU_CHECK_IMPORT"] == "1", snapshots: snapshots)
            if let first { try await YunYuFavoriteChecks.gallery(work: first, service: service, snapshots: snapshots) }
            try await YunYuCatalogChecks.discovery(service: service, snapshots: snapshots)
            try await snapshots.save(ContentView(service: service), name: "discover-live", width: 1200,
                                     height: 760, dark: false, delay: 12000)
            let gallery = YunYuGalleryView(service: service, onApply: { _ in })
            try await snapshots.save(gallery, name: "yunyu", width: 1000, height: 680, dark: false, delay: 1600)
            try await snapshots.save(gallery, name: "yunyu-narrow", width: 590, height: 580, dark: true, delay: 900)
            if let first {
                let works = try await service.list().items
                let detail = YunYuDetailView(selection: YunYuPreview(first, in: works), service: service, onApply: { _ in })
                try await snapshots.save(detail, name: "yunyu-stage", width: 1040, height: 585, dark: true)
                if let next = works.dropFirst().first {
                    let other = YunYuDetailView(selection: YunYuPreview(next, in: works), service: service, onApply: { _ in })
                    try await snapshots.save(other, name: "yunyu-stage-next", width: 1040, height: 585, dark: true)
                }
                try await snapshots.save(detail, name: "yunyu-detail", width: 690, height: 590, dark: true, delay: 1100)
                try await snapshots.save(detail, name: "yunyu-detail-small", width: 430, height: 415, dark: false)
            }
        }
        if let folder = ProcessInfo.processInfo.environment["YUNYU_CHECK_IMAGES"] {
            try await YunYuPreviewChecks.run(folder: folder, root: root, snapshots: snapshots)
        }
        print("离屏画廊检查完成，预览目录 \(destination.path)")
    }

    /// 验证分类和空视频页，旧规则仍然引用原来的素材范围。
    private static func checkLibrary(_ snapshots: GallerySnapshots, items: [MediaItem]) async throws {
        /// 共用正式页面，按分类分别渲染。
        func library(_ category: LibraryCategory, search: String = "") -> LibraryView {
            let selectedID = category == .all ? items[1].id : nil
            return LibraryView(selectionIDs: .constant(selectedID.map { [$0] } ?? []),
                        focusedItemID: .constant(selectedID), searchText: .constant(search),
                        category: .constant(category), showFavoritesOnly: .constant(false), favoritesPage: false,
                        onImport: {}, onApply: { _ in }, onShowDetail: { _ in })
        }
        precondition(LibraryCategory.allCases == [.all, .image, .video])
        precondition(LibraryCategory(type: nil) == .all)
        precondition(LibraryCategory(type: .video) == .video && LibraryCategory.video.mediaType == .video)
        precondition(LibraryCategory(type: .image) == .image && LibraryCategory.image.mediaType == .image)
        try await snapshots.save(library(.all), name: "library", width: 920, height: 580, dark: false)
        try await snapshots.save(library(.image), name: "library-images", width: 420, height: 460, dark: true)
        try await snapshots.save(library(.image, search: "无匹配作品"), name: "library-no-results", width: 420, height: 460, dark: true)
        try await snapshots.save(library(.video), name: "library-videos-empty", width: 420, height: 460, dark: true)
        let context = snapshots.container.mainContext
        let album = Album(name: "日落时分", items: Array(items.prefix(5)))
        let rule = Rule(album: album)
        context.insert(album)
        context.insert(rule)
        try context.save()
        try await snapshots.save(RuleDetailView(rule: rule), name: "legacy-rule", width: 460, height: 650, dark: true)
        let newRule = Rule()
        try await snapshots.save(RuleDetailView(rule: newRule), name: "new-rule", width: 460, height: 650, dark: false)
        precondition(newRule.album == nil)
        precondition(rule.album?.id == album.id && album.items.count == 5)
    }

    /// 仅使用独立偏好域。重建窗口读取上次布局，沉浸模式不能覆盖原来的选中色设置。
    private static func checkNavigation(_ snapshots: GallerySnapshots, catalog: YunYuCatalogConfiguration, service: YunYuCatalogService) async throws {
        let defaults = snapshots.defaults
        let key = MainLayout.storageKey
        precondition(key == "mainSidebarLayout" && MainLayout.immersive.rawValue == "compact")
        let destinations = MainDestination.browsing + MainDestination.online + MainDestination.desktop
        precondition(destinations == MainDestination.allCases, "每个页面都应有且仅有一个导航入口")
        // 离屏窗口没有系统工具栏，单独检查宽窄两种标签及二级页面的选中样式。
        try await snapshots.save(MainNavigation(selection: .constant(.discover), compact: false, overWallpaper: true),
                                 name: "navigation", width: 460, height: 60, dark: false)
        try await snapshots.save(MainNavigation(selection: .constant(.yunyu), compact: false),
                                 name: "navigation-plain", width: 460, height: 60, dark: false)
        try await snapshots.save(MainNavigation(selection: .constant(.rules), compact: true),
                                 name: "navigation-compact", width: 260, height: 60, dark: true)
        precondition(defaults.object(forKey: key) == nil)
        defaults.set("compact", forKey: key) // 原仅图标偏好应直接进入沉浸模式
        defer {
            defaults.removeObject(forKey: key)
            defaults.removeObject(forKey: "sidebarSelectionStyle")
        }
        try await snapshots.save(ContentView(service: service), name: "immersive", width: 1200, height: 760, dark: true) { view in
            precondition(mainScrollView(in: view, width: view.bounds.width) != nil, "主图应使用整个窗口宽度")
        }
        defaults.set("system", forKey: "sidebarSelectionStyle")
        try await snapshots.save(ContentView(service: service), name: "immersive-narrow", width: 720, height: 490, dark: false)
        let library = ContentView(service: service, manageLibrary: .constant(true))
        try await snapshots.save(library, name: "immersive-library", width: 1200, height: 760, dark: true)
        try await snapshots.save(library, name: "immersive-library-narrow", width: 680, height: 410, dark: false)
        try await snapshots.save(library, name: "immersive-library-short", width: 680, height: 340, dark: true)
        try await snapshots.save(SettingsView(catalog: catalog, page: .appearance, manageMedia: {}),
                                 name: "settings-immersive", width: 800, height: 560, dark: true)
        precondition(defaults.string(forKey: key) == MainLayout.immersive.rawValue)
        defaults.set(MainLayout.standard.rawValue, forKey: key)
        try await snapshots.save(ContentView(service: service), name: "standard", width: 1200, height: 760, dark: true) { view in
            precondition(mainScrollView(in: view, width: view.bounds.width) != nil, "主图应使用整个窗口宽度")
        }
        precondition(defaults.string(forKey: "sidebarSelectionStyle") == "system")
        print("标准与沉浸布局、旧偏好、明暗宽窄窗口与选中色偏好隔离检查通过")
    }

    /// 四张静态图片只生成一排缩略图，用两种主图高度检查全宽滚动和顶部安全区。
    private static func checkScrollLayout(_ snapshots: GallerySnapshots, items: [MediaItem], service: YunYuCatalogService) async throws {
        let stills = Array(items.filter { !$0.isFavorite && $0.type == .image }.prefix(4))
        precondition(stills.count == 4)
        let video = MediaItem(type: .video, fileURL: stills[0].fileURL, width: 3840, height: 2160,
                              duration: 67, frameRate: 60, sizeBytes: nil)
        precondition(DiscoverView.summary(for: video) == "动态壁纸  ·  3840 × 2160  ·  1:07  ·  60 FPS")
        video.duration = nil
        video.frameRate = nil
        precondition(DiscoverView.summary(for: video) == "动态壁纸  ·  3840 × 2160")
        let width: CGFloat = 1200
        for layout in [MainLayout.standard, .immersive] {
            let immersive = layout == .immersive
            let name = immersive ? "immersive" : "standard"
            let discovery = DiscoverView(service: service, target: YunYuDisplayTarget(), displays: [],
                                         items: stills, busy: false, onImport: {}, onBrowse: { _, _ in },
                                         onApply: { _ in }, onPreview: { _ in }, layout: layout)
            try await snapshots.save(discovery, name: "\(name)-scroll-boundary", width: width, height: 708, dark: true,
                                     verify: checkScrollWidth)
            // 模拟原生标题栏，确保两种布局都不在工具栏下方留空。
            let withToolbar = discovery.safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: 52)
            }
            try await snapshots.save(withToolbar, name: "\(name)-toolbar", width: width, height: 760, dark: false) { view in
                try await checkScrollWidth(in: view)
                guard let scroll = mainScrollView(in: view, width: view.bounds.width) else {
                    preconditionFailure("未找到发现页滚动区")
                }
                precondition(scroll.contentInsets.top == 0 && abs(scroll.bounds.height - view.bounds.height) < 1,
                             "\(layout.title)的主图应覆盖顶部安全区")
                if immersive {
                    precondition((scroll.documentView?.frame.height ?? 0) > view.bounds.height, "沉浸模式下仍应能向下浏览")
                }
            }
        }
        let library = LibraryView(selectionIDs: .constant([]), focusedItemID: .constant(nil), searchText: .constant(""),
                                  category: .constant(.all), showFavoritesOnly: .constant(false), favoritesPage: false,
                                  onImport: {}, onApply: { _ in }, onShowDetail: { _ in })
        try await snapshots.save(library, name: "library-scroll-boundary", width: 1128, height: 408, dark: false,
                                 verify: checkScrollWidth)
        let page = BrowserPage()
        let gallery = LibraryView(selectionIDs: .constant([]), focusedItemID: .constant(nil), searchText: .constant(""),
                                  category: .constant(.all), showFavoritesOnly: .constant(false), favoritesPage: false,
                                  onImport: {}, onApply: { _ in }, onShowDetail: { _ in }, page: page)
        try await snapshots.save(gallery, name: "library-offset", width: 720, height: 370, dark: true) { view in
            guard let scroll = mainScrollView(in: view, width: view.bounds.width) else { preconditionFailure() }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 220))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(250))
            precondition(abs(page.offset - 220) < 3, "未记录滚动位置 \(page.offset)")
        }
        try await snapshots.save(gallery, name: "library-restored", width: 720, height: 370, dark: true) { view in
            guard let scroll = mainScrollView(in: view, width: view.bounds.width) else { preconditionFailure() }
            precondition(abs(scroll.contentView.bounds.minY - 220) < 3, "切页后应恢复原有位置 \(scroll.contentView.bounds.minY)")
        }
        print("跨页滚动位置恢复通过")
        print("发现页临界高度和我的壁纸网格滚动宽度检查通过")
    }

    /// 用独立偏好和模拟时钟验证每日窗口、登录以外的规则、历史屏幕隔离及一周回退。
    private static func checkRotation(_ snapshots: GallerySnapshots, items: [MediaItem]) async throws {
        let defaults = snapshots.defaults
        let calendar = Calendar.current
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 8))!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: morning)!
        let before = morning.addingTimeInterval(-60)
        defaults.set(true, forKey: RotationOptions.morning)
        defaults.set(true, forKey: RotationOptions.login)
        precondition(!RotationOptions.loginDue(launchedAtLogin: false, at: morning, defaults: defaults))
        precondition(RotationOptions.loginDue(launchedAtLogin: true, at: morning, defaults: defaults))
        precondition(!RotationOptions.morningDue(at: before, defaults: defaults))
        precondition(RotationOptions.morningDue(at: morning, defaults: defaults))
        precondition(!RotationOptions.morningDue(at: morning.addingTimeInterval(14400), defaults: defaults))
        RotationOptions.setHeld(true, at: before, defaults: defaults)
        precondition(!RotationOptions.loginDue(launchedAtLogin: true, at: morning, defaults: defaults))
        precondition(!RotationOptions.morningDue(at: morning, defaults: defaults))
        precondition(RotationOptions.morningDue(at: tomorrow, defaults: defaults))
        defaults.set(tomorrow.timeIntervalSince1970, forKey: RotationOptions.morningDone)
        precondition(!RotationOptions.morningDue(at: tomorrow.addingTimeInterval(60), defaults: defaults))
        let latest = MediaItem(type: .image, fileURL: items[0].fileURL, lastUsedAt: morning)
        let older = MediaItem(type: .image, fileURL: items[1].fileURL, lastUsedAt: before)
        let unused = MediaItem(type: .image, fileURL: URL(fileURLWithPath: "/临时/秋山_20261231_3840x2160_4K_60fps.jpg"))
        precondition(unused.discoveryTitle == "秋山")
        defaults.set(true, forKey: RotationOptions.week)
        precondition(RotationOptions.candidates([latest, older, unused], at: tomorrow, defaults: defaults).map(\.id) == [unused.id])
        precondition(RotationOptions.candidates([latest, older], at: tomorrow, defaults: defaults).map(\.id) == [older.id])
        let screen = DesktopSummary(id: "a", name: "内建屏幕", resolution: "1920 × 1080", itemID: latest.id)
        let log = [History(media: unused, screenID: "b", result: "手动设置"),
                   History(media: latest, screenID: "a", result: "手动设置"),
                   History(media: older, screenID: "a", result: "自动切换")]
        precondition(MenuBarContentView.previous(in: log, for: screen)?.id == older.id)
        var trail = log + [History(media: unused, screenID: "a", result: "手动设置")]
        let back = WallpaperChanges.Origin.previous.rawValue
        trail.insert(History(media: older, screenID: "a", result: back), at: 0)
        let middle = DesktopSummary(id: "a", name: screen.name, resolution: screen.resolution, itemID: older.id)
        precondition(MenuBarContentView.previous(in: trail, for: middle)?.id == unused.id)
        trail.insert(History(media: unused, screenID: "a", result: back), at: 0)
        let first = DesktopSummary(id: "a", name: screen.name, resolution: screen.resolution, itemID: unused.id)
        precondition(MenuBarContentView.previous(in: trail, for: first) == nil)
        trail.insert(History(media: latest, screenID: "a", result: "随机更换"), at: 0)
        precondition(MenuBarContentView.previous(in: trail, for: screen)?.id == unused.id)
        let vertical = MediaItem(type: .image, fileURL: unused.fileURL, width: 2160, height: 3840)
        precondition(LibraryDimensions(orientation: .portrait, minimumShortSide: 2160).matches(vertical))
        precondition(!LibraryDimensions(orientation: .landscape).matches(vertical))
        precondition(!LibraryDimensions(minimumShortSide: 1080).matches(unused))
        precondition(LibraryDimensions().matches(unused))
        precondition(WallpaperGridMenu.count(width: 1150, spacing: 16, preferred: 6, automatic: 245) == 6)
        precondition(WallpaperGridMenu.count(width: 350, spacing: 16, preferred: 6, automatic: 245) == 1)
        precondition(WallpaperGridMenu.count(width: 1150, spacing: 16, preferred: 0, automatic: 245) == 4)
        let library = BrowserPage(), favorites = BrowserPage()
        library.search = "自然"
        library.category = .video
        library.move(to: "work:7")
        precondition(favorites.search.isEmpty && favorites.category == .all && favorites.highlighted == nil)
        precondition(library.neighbor(["work:7", "work:8"], step: 1) == "work:8")
        try await snapshots.save(RotationSettings { EmptyView() }, name: "rotation", width: 740, height: 520, dark: false)
        let menu = MenuBarContentView(readScreens: { _ in
            [DesktopSummary(id: "a", name: "内建显示屏", resolution: "3024 × 1964", itemID: items[1].id),
             DesktopSummary(id: "b", name: "外接显示器", resolution: "2560 × 1440", itemID: items[0].id)]
        })
        try await snapshots.save(menu, name: "menubar", width: 332, height: 410, dark: true)
        print("晨间补换、跨年暂停、去重回退、分屏上一张、标题清理及分页状态通过")
    }

    /// 分多次检查可视区和文档宽度，避免单次快照刚好落在交替排版中宽度正常的一帧。
    private static func checkScrollWidth(in view: NSView) async throws {
        guard let scroll = mainScrollView(in: view, width: view.bounds.width), let document = scroll.documentView else {
            preconditionFailure("未找到壁纸滚动区")
        }
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(16))
            view.layoutSubtreeIfNeeded()
            precondition(abs(scroll.contentSize.width - scroll.bounds.width) < 1 &&
                         abs(document.frame.width - scroll.bounds.width) < 1, "滚动条不应改变壁纸网格宽度")
        }
    }

    /// 测试页面只包含一个主滚动区，跳过导航控件里的小型滚动视图。
    private static func mainScrollView(in view: NSView, width: CGFloat) -> NSScrollView? {
        if let scroll = view as? NSScrollView, abs(scroll.bounds.width - width) < 1 { return scroll }
        for child in view.subviews {
            if let scroll = mainScrollView(in: child, width: width) { return scroll }
        }
        return nil
    }

    /// 将完整分栏挂入独立窗口，核对旧偏好、窄窗和各页的按需加载，避免读取真实素材目录。
    private static func checkSettings(_ snapshots: GallerySnapshots, catalog: YunYuCatalogConfiguration,
                                      storage: StorageService) async throws {
        let defaults = snapshots.defaults
        let feed = "https://example.invalid/version/version.json"
        defaults.set(feed, forKey: "updateFeedURL")
        defaults.set("#AF52DE", forKey: "themeColorHex")
        defaults.set("system", forKey: "themeMode")
        defaults.set(true, forKey: "performanceMonitorEnabled")
        defer {
            for key in ["updateFeedURL", "themeColorHex", "themeMode", "performanceMonitorEnabled"] {
                defaults.removeObject(forKey: key)
            }
        }
        let pages: [(SettingsPage, String)] = [(.general, "general"), (.appearance, "appearance"),
            (.video, "video"), (.storage, "storage"), (.advanced, "advanced")]
        precondition(pages.map(\.0) == SettingsPage.allCases)
        for (page, name) in pages {
            let window = SettingsView(catalog: catalog, page: page, storageService: storage) {
                preconditionFailure("查看设置时不应自动管理素材")
            }
            .tint(ThemeColor.color(from: "#AF52DE"))
            try await snapshots.save(window, name: "settings-" + name, width: 800, height: 560, dark: false, delay: 340)
            try await snapshots.save(window, name: "settings-" + name + "-narrow", width: 600, height: 440,
                                     dark: true, delay: 340)
        }
        precondition(defaults.string(forKey: "updateFeedURL") == feed)
        precondition(defaults.string(forKey: "themeColorHex") == "#AF52DE")
        precondition(defaults.string(forKey: "themeMode") == "system")
        precondition(defaults.bool(forKey: "performanceMonitorEnabled") && !defaults.bool(forKey: "autoCheckUpdates"))
        print("设置五类分栏、明暗宽窄快照及旧偏好保留检查通过")
    }
}

// GallerySnapshots：离屏窗口按指定尺寸渲染，预览不写入应用目录。
struct GallerySnapshots {
    let container: ModelContainer
    let defaults: UserDefaults
    let destination: URL

    // save：等待异步缩略图完成后以逻辑点尺寸导出，避免依赖实际显示器缩放。
    func save<V: View>(_ content: V, name: String, width: CGFloat, height: CGFloat, dark: Bool, delay: Int = 650,
                       verify: ((NSView) async throws -> Void)? = nil) async throws {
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
        try await verify?(view)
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
