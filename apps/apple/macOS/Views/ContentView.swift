import AppKit // NSApp
import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据
import UniformTypeIdentifiers // 文件类型识别

// ContentView：主界面，统一管理顶部导航、列表和详情预览
struct ContentView: View {
    let service: YunYuCatalogService
    @Binding var manageLibrary: Bool

    /// 设置窗口和主窗口共享同一图库配置，重开主窗口时仍能接收素材管理请求。
    init(service: YunYuCatalogService, manageLibrary: Binding<Bool> = .constant(false)) {
        self.service = service
        _manageLibrary = manageLibrary
    }
    @AppStorage(MainLayout.storageKey) private var layout: MainLayout = .standard
    @State private var compactNavigation = false
    @State private var wallpaperBehindToolbar = false

    @Environment(\.modelContext) private var modelContext // SwiftData 上下文
    @Query(sort: \MediaItem.createdAt, order: .reverse) private var items: [MediaItem] // 素材列表

    @State private var library = BrowserPage()
    @State private var favorites = BrowserPage()
    @State private var catalog = BrowserPage()
    @State private var discover = BrowserPage()
    @State private var hover = HoverPlayback()
    @State private var quickDownload: DiscoveryDownload?
    @Query(sort: \Rule.priority, order: .reverse) private var rules: [Rule] // 规则列表
    @State private var selectedRuleID: UUID? // 选中规则 ID
    private var selectedRule: Rule? { rules.first { $0.id == selectedRuleID } } // 当前规则
    @State private var destination: MainDestination = .discover
    @State private var showingImporter = false // 是否展示导入弹窗
    @State private var alertMessage: String? // 提示消息
    private let changes = WallpaperChanges.shared
    @State private var displayTarget = YunYuDisplayTarget()
    @State private var displays: [DesktopSummary] = []
    @State private var bingStore = BingWallpaperStore() // Bing 壁纸状态
    @State private var pexelsStore = PexelsWallpaperStore() // Pexels 壁纸状态
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true // 自动检查更新
    @AppStorage("updateFeedURL") private var updateFeedURL = AppBrand.updateFeedURL // 更新 JSON 地址
    @AppStorage("lastUpdateCheck") private var lastUpdateCheck = 0.0 // 上次检查时间
    @State private var updateAlert: UpdateAlertItem? // 更新提示
    @State private var isDownloadingUpdate = false // 下载中
    @State private var downloadProgress: Double = 0 // 下载进度
    @State private var didAutoCheckUpdate = false // 防止重复检查
    @State private var preview: GalleryPreview? // 打开时固定浏览顺序，收藏变化不打断切图

    private var mainNavigation: some View {
        NavigationStack {
            contentColumn
                .environment(\.quickWallpaper, quickDownload == nil && !changes.busy ? QuickWallpaperAction(apply: quickApply) : nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onPreferenceChange(WallpaperBehindToolbar.self) { wallpaperBehindToolbar = $0 }
                .navigationTitle(destination.rawValue)
                .toolbar(removing: .title)
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        DesktopMenu(items: items, target: displayTarget, open: openDesktop, displays: $displays)
                    }
                    ToolbarItem(placement: .principal) {
                        MainNavigation(selection: $destination, compact: compactNavigation,
                                       overWallpaper: destination == .discover && wallpaperBehindToolbar)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    if destination == .discover {
                        ToolbarItem(placement: .primaryAction) {
                            Button(layout.switchTitle, systemImage: layout.switchIcon) {
                                layout = layout.alternate
                            }
                            .help(layout.switchTitle)
                        }
                    }
                }
        }
        // 仅跨过宽度阈值时更新工具栏，拖动窗口时保留页面身份和搜索状态。
        .onGeometryChange(for: Bool.self) { $0.size.width < 900 } action: { compactNavigation = $0 }
        .onChange(of: manageLibrary, initial: true) {
            guard manageLibrary else { return }
            manageLibrary = false
            browse(.library, type: nil)
        }
        .dropDestination(for: URL.self, isEnabled: destination == .discover || destination == .library) { urls, _ in
            let supported = urls.filter(Self.supportsDrop)
            guard !supported.isEmpty else {
                alertMessage = "请拖入图片或视频文件。"
                return
            }
            Task { await handleImport(.success(supported)) }
        }
    }

    private var browser: some View {
        mainNavigation
        .onChange(of: destination) { hover.stop(); cancelQuickDownload() }
        .onChange(of: preview?.id) { hover.stop() }
        .onChange(of: service.source) {
            cancelQuickDownload()
            catalog = BrowserPage()
            discover = BrowserPage()
            favorites = BrowserPage()
        }
        .onChange(of: displayTarget.screenID) { cancelQuickDownload() }
        .onChange(of: displayTarget.fitMode) { cancelQuickDownload() }
        .onChange(of: displayTarget.selectedIDs) { cancelQuickDownload() }
        .onChange(of: displayTarget.pixelSizes) { cancelQuickDownload() }
        .onDisappear { hover.stop(); cancelQuickDownload() }
        .task(id: quickDownload?.id) { await runQuickDownload() }
        .overlay(alignment: .bottom) {
            if let quickDownload {
                DownloadProgress(request: quickDownload, cancel: cancelQuickDownload)
            }
        }
    }

    var body: some View {
        browser
        .task { // 自动更新检查
            await autoCheckUpdateIfNeeded()
        }
        .fileImporter( // 导入文件弹窗
            isPresented: $showingImporter, // 是否显示
            allowedContentTypes: [.image, .movie], // 允许图片和视频
            allowsMultipleSelection: true // 允许多选
        ) { result in
            Task { @MainActor in
                await handleImport(result) // 异步处理导入结果
            }
        }
        .alert("", isPresented: Binding( // 弹窗提示
            get: { alertMessage != nil }, // 是否显示
            set: { _ in alertMessage = nil } // 关闭时清空
        )) {
            Button("好") { alertMessage = nil } // 确认按钮
        } message: {
            Text(alertMessage ?? "") // 显示提示内容
        }
        .alert(item: $updateAlert) { alert in
            if let release = alert.release {
                return Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    primaryButton: .default(Text(alert.primaryButton)) {
                        Task { await downloadUpdate(release) }
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("好"))
            )
        }
        .overlay(alignment: .top) {
            if isDownloadingUpdate {
                HStack(spacing: 12) {
                    ProgressView(value: downloadProgress)
                        .frame(width: 180)
                    Text("下载更新 \(Int(downloadProgress * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassPanel(cornerRadius: 14)
                .padding(.top, 12)
            }
        }
        .overlay(alignment: .bottom) { WallpaperFeedback(changes: changes) }
        .sheet(item: $preview) { selection in
            MediaDetailView(selection: selection, target: displayTarget,
                            isSettingWallpaper: .constant(changes.busy)) { item in
                preview = nil
                apply(item)
            }
        }
        .environment(\.hoverPlayback, hover)
        .environment(\.activeWallpaperURL, activeURL)
        .environment(\.linkedFavoriteKeys, Set(items.filter(\.isFavorite).compactMap(\.catalogKey)))
    }

    /// 只有选中的屏幕确实在使用同一文件时，详情才显示使用中。
    private var activeURL: URL? {
        guard let id = DiscoverySelection.current(displays, target: displayTarget.screenID) else { return nil }
        let targets = displays.filter { displayTarget.screenID == "all" || $0.id == displayTarget.screenID }
        guard targets.allSatisfy({ $0.fit == nil || $0.fit == displayTarget.fitMode }) else { return nil }
        return items.first(where: { $0.id == id })?.fileURL
    }

    /// 右键直接设置沿用发现页下载校验，选中动态分类时明确要求视频成品。
    private func quickApply(_ work: YunYuWork, video: Bool) {
        guard quickDownload == nil, !changes.busy, displayTarget.screen != nil else { return }
        hover.stop()
        quickDownload = DiscoveryDownload(work: work, target: displayTarget, preferVideo: video)
    }

    /// 离开页面或更换目标时取消下载，避免延迟改变桌面。
    private func cancelQuickDownload() {
        quickDownload?.transfer.cancel()
        quickDownload = nil
    }

    /// 完整性校验、导入和屏幕检查通过后才交给统一的手动设置入口。
    private func runQuickDownload() async {
        guard let request = quickDownload else { return }
        defer { if quickDownload === request { quickDownload = nil } }
        do {
            try await request.run(service: service, context: modelContext, target: displayTarget) { item in
                if quickDownload === request { apply(item) }
            }
            if quickDownload === request, let failure = request.transfer.failure { alertMessage = failure }
        } catch {
            if !Task.isCancelled && quickDownload === request { alertMessage = YunYuError.message(for: error) }
        }
    }

    /// 顶部显示器菜单沿用逐屏预览，空库时打开图库。
    private func openDesktop(_ item: MediaItem?) {
        if let selected = item ?? items.first {
            preview = GalleryPreview(item: selected, in: items, desktop: true)
        } else {
            browse(.yunyu, type: nil)
        }
    }

    // apply：发现、画廊和大图详情共用用户选择的目标和适配方式。
    private func apply(_ item: MediaItem) {
        guard displayTarget.screen != nil, !changes.busy else { return }
        do { try DiscoverySample.retain(item, in: modelContext) }
        catch {
            alertMessage = "无法保存内置壁纸：\(error.localizedDescription)"
            return
        }
        applyWallpaper(for: item, fitMode: displayTarget.fitMode, screenID: displayTarget.screenID)
    }

    // browse：从发现分区进入完整列表时携带对应媒体类型。
    private func browse(_ section: MainDestination, type: MediaType?) {
        if section == .yunyu {
            catalog.mediaType = type
            catalog.store.show(.library)
            catalog.offset = 0
        }
        if section == .library {
            library.category = LibraryCategory(type: type)
            library.search = ""
            library.onlyFavorites = false
            library.selected.removeAll()
            library.focused = nil
            library.offset = 0
        }
        destination = section
    }

    @ViewBuilder
    private var contentColumn: some View {
        switch destination {
        case .discover:
            DiscoverView(service: service, target: displayTarget, displays: displays,
                         items: items, busy: changes.busy, onImport: { showingImporter = true },
                         onBrowse: browse, onApply: apply, onPreview: { preview = $0 }, previewOpen: preview != nil,
                         layout: layout, page: discover)
                .id(ObjectIdentifier(discover))
        case .library, .favorites:
            @Bindable var page = destination == .favorites ? favorites : library
            LibraryView(selectionIDs: $page.selected, focusedItemID: $page.focused, searchText: $page.search,
                        category: $page.category, showFavoritesOnly: $page.onlyFavorites,
                        favoritesPage: destination == .favorites,
                        yunYuTarget: displayTarget,
                        yunYuService: service,
                        onImport: { showingImporter = true }, onApply: apply, onShowDetail: { preview = $0 }, page: page)
                .id(destination)
                .id(ObjectIdentifier(page))
        case .yunyu:
            YunYuGalleryView(service: service, onApply: apply,
                             target: displayTarget, initialType: catalog.mediaType, page: catalog)
                .id(ObjectIdentifier(catalog))
        case .bing:
            BingWallpapersView(store: bingStore) // Bing 壁纸
        case .pexels:
            PexelsWallpapersView(store: pexelsStore) // Pexels 壁纸
        case .recent:
            WallpaperHistoryView(target: displayTarget, busy: changes.busy, onPreview: { preview = $0 }) { item, screenID in
                applyWallpaper(for: item, fitMode: displayTarget.fitMode, screenID: screenID)
            }
        case .rules:
            // 自动切换只在页面内部划分规则列表和详情，主导航仍然驻留在工具栏。
            RotationSettings {
                HSplitView {
                    RulesView(selectedRuleID: $selectedRuleID)
                        .frame(minWidth: 180, idealWidth: 220, maxWidth: 300)
                    detailColumn.frame(minWidth: 370, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        case .seasonalDecoration:
            SeasonalAtmosphereSettingsView() // 独立双栏季节装饰配置页
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let rule = selectedRule { RuleDetailView(rule: rule).padding() }
        else { ContentUnavailableView("请选择规则", systemImage: "clock.arrow.circlepath") }
    }

    /// Finder 拖放仅接受本地图片和影片，排除网络链接、目录及不可用路径。
    static func supportsDrop(_ url: URL) -> Bool {
        guard url.isFileURL, let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey]),
              values.isRegularFile == true, let type = values.contentType else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie)
    }

    private func handleImport(_ result: Result<[URL], Error>) async { // 处理导入
        switch result { // 根据结果处理
        case .success(let urls):
            LogCenter.log("[导入] 选择了 \(urls.count) 个文件") // 关键步骤日志
            for url in urls { // 遍历导入
                await importOne(url) // 逐个等待，保持批量导入顺序
            }
        case .failure(let error):
            alertMessage = "导入失败：\(error.localizedDescription)" // 提示失败
        }
    }

    private func importOne(_ url: URL) async { // 导入单个文件
        do {
            let result = try await MediaImportService.importMedia(from: url) // 调用导入服务
            modelContext.insert(result.item) // 写入数据库
        } catch {
            LogCenter.log("[导入] 导入失败：\(url.lastPathComponent) \(error.localizedDescription)", level: .error) // 失败日志
            alertMessage = "导入失败：\(url.lastPathComponent)" // 提示失败
        }
    }

    // applyWallpaper：在主 actor 发起异步壁纸应用，界面无需等待图片合成而阻塞。
    private func applyWallpaper(for item: MediaItem, fitMode: FitMode, screenID: String) {
        guard !changes.busy else { return }
        Task {
            do {
                try await changes.apply(item, to: screenID == "all" ? nil : screenID, fit: fitMode, origin: .manual, in: modelContext)
            } catch is CancellationError {
                return
            } catch {
                LogCenter.log("[壁纸] 设置失败：\(error.localizedDescription)", level: .error)
                alertMessage = "设置壁纸失败：\(error.localizedDescription)"
            }
        }
    }

    @MainActor
    private func autoCheckUpdateIfNeeded() async {
        guard !didAutoCheckUpdate, autoCheckUpdates else { return }
        didAutoCheckUpdate = true
        guard let url = URL(string: updateFeedURL), !updateFeedURL.isEmpty else { return }
        do {
            let result = try await UpdateService.checkUpdates(from: url)
            lastUpdateCheck = Date().timeIntervalSince1970
            if case let .updateAvailable(release, isMandatory) = result {
                updateAlert = .available(release, isMandatory: isMandatory)
            }
        } catch {
            LogCenter.log("[更新] 自动检查失败：\(error.localizedDescription)", level: .warning)
        }
    }

    @MainActor
    private func downloadUpdate(_ release: UpdateService.UpdateRelease) async {
        guard !isDownloadingUpdate else { return }
        isDownloadingUpdate = true
        downloadProgress = 0
        defer { isDownloadingUpdate = false }
        LogCenter.log("[更新] 开始后台下载更新包")
        let result = await UpdateService.downloadUpdate(release) { value in
            downloadProgress = value
        }
        switch result {
        case .success(let fileURL):
            UpdateService.revealInFinder(fileURL)
            if NSApp.isActive {
                updateAlert = UpdateAlertItem(
                    title: "下载完成",
                    message: "已下载更新包，可在 Finder 中手动替换应用。\n目录：\(fileURL.deletingLastPathComponent().path)",
                    primaryButton: "好",
                    release: nil
                )
            } else {
                LogCenter.log("[更新] 下载完成，应用未前台显示，跳过弹窗提示")
            }
        case .failure(let error):
            updateAlert = UpdateAlertItem(
                title: "下载失败",
                message: error.localizedDescription,
                primaryButton: "好",
                release: nil
            )
        }
    }
}

/// 手动检查和启动检查共用更新提示，确保同版本补发时能看出构建号变化。
struct UpdateAlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let primaryButton: String
    let release: UpdateService.UpdateRelease?

    /// 只有对外版本号相同时才在标题中额外展示构建号。
    static func available(_ release: UpdateService.UpdateRelease, isMandatory: Bool,
                          currentVersion: String = UpdateService.currentVersionString()) -> Self {
        let sameVersion = UpdateService.compareVersion(currentVersion, release.version) == .orderedSame
        let title = sameVersion ? "\(release.version) 有新构建 \(release.build)" : "发现新版本 \(release.version)"
        return Self(title: title + (isMandatory ? "（需要更新）" : ""),
                    message: release.notes.isEmpty ? "点击下载更新。" : release.notes,
                    primaryButton: "下载更新", release: release)
    }
}

// MediaRow：素材列表行
struct MediaRow: View {
    let item: MediaItem // 素材
    let isActive: Bool // 是否使用中

    init(item: MediaItem, isActive: Bool = false) { // 初始化
        self.item = item // 素材
        self.isActive = isActive // 使用中态
    }

    var body: some View { // 行布局
        HStack(spacing: 12) { // 横向布局
            ThumbnailView(item: item) // 缩略图
                .frame(width: 48, height: 36) // 尺寸
                .clipShape(.rect(cornerRadius: 6)) // 圆角

            VStack(alignment: .leading, spacing: 4) { // 垂直布局
                Text(item.discoveryTitle) // 文件名
                    .lineLimit(1) // 单行
                Text(detailText) // 详情文字
                    .font(.caption) // 小字
                    .foregroundStyle(.secondary) // 次要颜色
            }

            Spacer(minLength: 0) // 占位

            if isActive { // 使用中标识
                Text("使用中") // 文案
                    .font(.caption) // 小字
                    .foregroundStyle(.white) // 白色
                    .padding(.horizontal, 8) // 左右内边距
                    .padding(.vertical, 4) // 上下内边距
                    .background(.black.opacity(0.5)) // 背景
                    .clipShape(.rect(cornerRadius: 6)) // 圆角
            }
        }
        .padding(.vertical, 4) // 上下内边距
    }

    private var detailText: String { // 详情文字
        switch item.type { // 按类型显示
        case .image:
            let width = item.width.map { Int($0) } // 宽度
            let height = item.height.map { Int($0) } // 高度
            if let width, let height { // 同时存在
                return "图片 · \(width)x\(height)" // 展示尺寸
            }
            return "图片" // 无尺寸
        case .video:
            if let duration = item.duration { // 有时长
                return "视频 · \(formatDuration(duration))" // 展示时长
            }
            return "视频" // 无时长
        }
    }

    private func formatDuration(_ duration: Double) -> String { // 格式化时间
        let total = Int(duration) // 总秒数
        let minutes = total / 60 // 分钟
        let seconds = total % 60 // 秒
        return String(format: "%d:%02d", minutes, seconds) // 返回字符串
    }
}

// ThumbnailView：素材缩略图
// ThumbnailView 移到 MediaComponents.swift

#Preview { // 预览
    ContentView(service: YunYuCatalogConfiguration().service) // 预览内容
        .modelContainer(for: MediaItem.self, inMemory: true) // 使用内存模型
}

// MediaCard 移到 MediaComponents.swift

// TiledImageView 移到 MediaComponents.swift

extension EnvironmentValues {
    /// 只传递显示状态和明确操作，卡片不持有下载任务或桌面服务。
    @Entry var activeWallpaperURL: URL?
    @Entry var linkedFavoriteKeys: Set<String> = []
    @Entry var quickWallpaper: QuickWallpaperAction?
    @Entry var browserPage: BrowserPage?
    @Entry var preferDynamic = false
}

/// 每个主导航页各自持有轻量数据。切页销毁原视图，保留查询、选择和偏移，不保留图片或播放器。
@Observable final class BrowserPage {
    var selected: Set<UUID> = []
    var focused: UUID?
    var search = ""
    var category = LibraryCategory.all
    var onlyFavorites = false
    var scope = LibraryView.FavoriteScope.all
    var viewMode = LibraryView.ViewMode.grid
    var mediaType: MediaType?
    var onlineID: String?
    var featured: UUID?
    var highlighted: String? {
        didSet { if keyboardTarget != highlighted { keyboardTarget = nil } }
    }
    var keyboardTarget: String?

    /// 鼠标选中不强制滚动，只有键盘导航才需要确保目标可见。
    func move(to id: String) {
        highlighted = id
        keyboardTarget = id
    }
    let store = YunYuCatalogStore()
    @ObservationIgnored var offset: CGFloat = 0
    @ObservationIgnored var scrollKey = ""

    /// 使用可见顺序计算相邻卡片，筛选变化后旧的选择不再生效。
    func neighbor(_ ids: [String], step: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let highlighted, let current = ids.firstIndex(of: highlighted) else { return ids.first }
        let next = current + step
        return ids.indices.contains(next) ? ids[next] : nil
    }
}

/// 只记录纵向位置，滚动时不发布可观察变更。过滤条件不同则从顶部开始。
struct BrowserScroll: ViewModifier {
    let page: BrowserPage
    let key: String
    @State private var position = ScrollPosition(edge: .top)
    @State private var ready = false

    /// 绑定到实际滚动容器，恢复时不附加动画。
    func body(content: Content) -> some View {
        content.scrollPosition($position)
            .onAppear {
                if page.scrollKey == key, page.offset > 0 { position.scrollTo(y: page.offset) }
                else { page.offset = 0; page.scrollKey = key }
                ready = true
            }
            .onChange(of: page.keyboardTarget) {
                if let id = page.keyboardTarget { position.scrollTo(id: id) }
            }
            .onChange(of: key) {
                page.scrollKey = key
                page.offset = 0
                page.highlighted = nil
                position.scrollTo(edge: .top)
            }
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentOffset.y + $0.contentInsets.top).rounded() }
                action: { _, y in if ready && page.scrollKey == key { page.offset = y } }
    }
}

/// 卡片只需提交作品和首选类型，具体下载路径、取消与进度统一交由主窗口管理。
struct QuickWallpaperAction {
    let apply: (YunYuWork, Bool) -> Void
}

/// 进度百分比只刷新浮层，避免每个进度事件都重算整个图库。
private struct DownloadProgress: View {
    let request: DiscoveryDownload
    let cancel: () -> Void

    var body: some View {
        HStack {
            Text(request.work.title).lineLimit(1)
            ProgressView(value: Double(request.transfer.percent), total: 100).frame(width: 110)
            Button("取消", action: cancel)
        }
        .padding(12).glassPanel(cornerRadius: 16).padding()
    }
}
