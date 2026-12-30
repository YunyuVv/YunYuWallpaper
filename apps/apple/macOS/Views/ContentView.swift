import AppKit // 使用 NSImage
import AppKit // NSApp
import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据
import UniformTypeIdentifiers // 文件类型识别

// ContentView：主界面，包含侧栏、列表和详情预览
struct ContentView: View {
    let catalog: YunYuCatalogConfiguration
    @Binding var manageLibrary: Bool

    /// 设置窗口和主窗口共享同一图库配置，重开主窗口时仍能接收素材管理请求。
    init(catalog: YunYuCatalogConfiguration = YunYuCatalogConfiguration(), manageLibrary: Binding<Bool> = .constant(false)) {
        self.catalog = catalog
        _manageLibrary = manageLibrary
    }
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.system // 主题色
    @AppStorage("sidebarSelectionStyle") private var sidebarSelectionStyle = "custom" // 侧栏选中样式
    @AppStorage(MainSidebarLayout.storageKey) private var sidebarLayout: MainSidebarLayout = .standard
    private var immersive: Bool { sidebarLayout == .immersive }
    private var navigationInset: CGFloat { immersive ? ImmersiveNavigation.clearance : 0 }

    // SidebarSection：以浏览、来源和桌面操作分组，日志在监控与诊断中查看。
    enum SidebarSection: String, Identifiable {
        case discover = "发现", favorites = "收藏", library = "我的壁纸"
        case yunyu = "云屿图库", bing = "Bing 每日壁纸", pexels = "Pexels"
        case recent = "最近使用", rules = "自动切换", seasonalDecoration = "季节装饰"

        static let browsing: [Self] = [.discover, .yunyu, .library, .favorites]
        static let online: [Self] = [.bing, .pexels]
        static let desktop: [Self] = [.recent, .rules, .seasonalDecoration]

        var id: String { rawValue }
        var systemImage: String {
            switch self {
            case .discover: "safari"
            case .favorites: "heart"
            case .library: "photo.on.rectangle.angled"
            case .yunyu: "cloud.sun"
            case .bing: "globe.asia.australia"
            case .pexels: "camera"
            case .recent: "clock.arrow.circlepath"
            case .rules: "arrow.triangle.2.circlepath"
            case .seasonalDecoration: "leaf"
            }
        }
    }

    @Environment(\.modelContext) private var modelContext // SwiftData 上下文
    @Query(sort: \MediaItem.createdAt, order: .reverse) private var items: [MediaItem] // 素材列表

    @State private var selectionIDs: Set<UUID> = [] // 选中素材的 ID 集合
    @State private var focusedItemID: UUID? // 当前详情素材
    @Query(sort: \Album.name, order: .forward) private var albums: [Album] // 相册列表
    @Query(sort: \Rule.priority, order: .reverse) private var rules: [Rule] // 规则列表
    @State private var selectedRuleID: UUID? // 选中规则 ID
    private var selectedRule: Rule? { rules.first { $0.id == selectedRuleID } } // 当前规则
    @State private var sidebarSelection: SidebarSection = .discover // 当前侧栏选择
    @State private var columnVisibility: NavigationSplitViewVisibility = .all // 列显示
    @State private var showingImporter = false // 是否展示导入弹窗
    @State private var alertMessage: String? // 提示消息
    private let changes = WallpaperChanges.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var composition: FeaturedComposition?
    @State private var displayTarget = YunYuDisplayTarget()
    @State private var searchText = "" // 搜索文本
    @State private var libraryCategory: LibraryCategory = .all // 我的壁纸分类与收藏类型筛选
    @State private var showFavoritesOnly = false // 仅收藏
    @State private var bingStore = BingWallpaperStore() // Bing 壁纸状态
    @State private var pexelsStore = PexelsWallpaperStore() // Pexels 壁纸状态
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true // 自动检查更新
    @AppStorage("updateFeedURL") private var updateFeedURL = AppBrand.updateFeedURL // 更新 JSON 地址
    @AppStorage("lastUpdateCheck") private var lastUpdateCheck = 0.0 // 上次检查时间
    @State private var updateAlert: UpdateAlertItem? // 更新提示
    @State private var isDownloadingUpdate = false // 下载中
    @State private var downloadProgress: Double = 0 // 下载进度
    @State private var didAutoCheckUpdate = false // 防止重复检查
    @Environment(\.colorScheme) private var colorScheme // 亮/暗模式
    @State private var preview: GalleryPreview? // 打开时固定浏览顺序，收藏变化不打断切图

    var body: some View { // 主界面
        Group {
            if usesTwoColumnLayout { // 壁纸浏览和设置使用双栏
                NavigationSplitView(columnVisibility: visibleColumns) {
                    sidebarList // 侧栏
                } detail: { // 右侧作为内容
                    browsingPanel // 内容列
                }
            } else { // 其余模块三栏
                NavigationSplitView(columnVisibility: visibleColumns) { // 三栏布局
                    sidebarList // 侧栏
                } content: { // 中间栏内容
                    // 规则列还要容纳悬浮导航，给名称和开关保留相同的可用宽度。
                    browsingPanel
                        .navigationSplitViewColumnWidth(min: 190 + navigationInset, ideal: 240 + navigationInset)
                } detail: { // 右侧详情
                    detailColumn // 详情列
                }
            }
        }
        .onPreferenceChange(DiscoveryColor.self) { composition = $0 }
        .onChange(of: manageLibrary, initial: true) {
            guard manageLibrary else { return }
            manageLibrary = false
            browse(.library, type: nil)
        }
        .dropDestination(for: URL.self, isEnabled: sidebarSelection == .discover || sidebarSelection == .library) { urls, _ in
            let supported = urls.filter(Self.supportsDrop)
            guard !supported.isEmpty else {
                alertMessage = "请拖入图片或视频文件。"
                return
            }
            Task { await handleImport(.success(supported)) }
        }
        .onChange(of: sidebarLayout) {
            if !immersive { columnVisibility = .all }
        }
        .onChange(of: sidebarSelection) { old, _ in
            if old == .library || old == .favorites { libraryCategory = .all }
            selectionIDs = []
            focusedItemID = nil
            searchText = ""
            showFavoritesOnly = false
        }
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
    }

    private var usesTwoColumnLayout: Bool {
        sidebarSelection != .rules
    }

    /// 保持内容视图身份稳定，切换时只收起原生侧栏。规则页仍需显示规则列表和详情。
    private var visibleColumns: Binding<NavigationSplitViewVisibility> {
        guard immersive else { return $columnVisibility }
        return .constant(usesTwoColumnLayout ? .detailOnly : .doubleColumn)
    }

    /// 悬浮导航属于内容区。发现页自己处理主图和控件，其余页面整体避开导航。
    private var browsingPanel: some View {
        contentColumn
            .padding(.leading, sidebarSelection == .discover ? 0 : navigationInset)
            .background {
                if immersive { Color(nsColor: .windowBackgroundColor) }
            }
            .overlay(alignment: .leading) {
                if immersive && preview == nil {
                    ImmersiveNavigation(selection: $sidebarSelection, items: items, target: displayTarget,
                                        accent: sidebarSelectionStyle == "custom" ? ThemeColor.color(from: themeColorHex) : Color(nsColor: .controlAccentColor),
                                        openDesktop: openDesktop, showStandard: { sidebarLayout = .standard })
                }
            }
    }

    /// 由分栏可见性控制收起，保留原生列宽约束，便于从沉浸模式恢复。
    private var sidebarList: some View {
        sidebarContent.navigationSplitViewColumnWidth(min: 172, ideal: 202, max: 270)
    }

    @ViewBuilder
    private var sidebarContent: some View {
        if immersive {
            Color.clear.toolbar(removing: .sidebarToggle)
        } else {
            VStack(spacing: 0) {
                if sidebarSelectionStyle == "custom" {
                    List { sidebarGroups }
                } else {
                    List(selection: $sidebarSelection) { sidebarGroups }
                }
                sidebarFooter
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .background {
                if sidebarSelection == .discover, !reduceTransparency, let composition {
                    let tone = Color(red: composition.red, green: composition.green, blue: composition.blue)
                    LinearGradient(colors: [tone.opacity(colorScheme == .dark ? 0.32 : 0.21), .clear],
                                   startPoint: .top, endPoint: .bottom)
                }
            }
        }
    }

    /// 标准模式保留原来的设置与布局快捷入口。
    private var sidebarFooter: some View {
        HStack(spacing: 4) {
            SettingsLink {
                Label("设置", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("设置")
            Button {
                sidebarLayout = .immersive
            } label: {
                Label("切换到沉浸模式", systemImage: "chevron.left.2")
                    .labelStyle(.iconOnly)
                    .frame(width: 34, height: 30)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("切换到沉浸模式")
        }
        .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
        .padding(10)
    }

    @ViewBuilder
    private var sidebarGroups: some View {
        sidebarRows(SidebarSection.browsing)
        Section { sidebarRows(SidebarSection.online) } header: { sidebarHeading("在线探索") }
        Section { sidebarRows(SidebarSection.desktop) } header: { sidebarHeading("桌面") }
        DesktopSidebar(items: items, target: displayTarget, floating: false, open: openDesktop)
    }

    /// 两种导航进入同一个逐屏预览，空库沿用图库入口。
    private func openDesktop(_ item: MediaItem?) {
        if let selected = item ?? items.first {
            preview = GalleryPreview(item: selected, in: items, desktop: true)
        } else {
            browse(.yunyu, type: nil)
        }
    }

    // sidebarHeading：分区标题在自定义深色侧栏中也保持可读。
    private func sidebarHeading(_ title: String) -> some View {
        Text(title).foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.66) : Color.black.opacity(0.55))
    }

    // sidebarRows：两种选中风格共享相同的入口顺序。
    private func sidebarRows(_ sections: [SidebarSection]) -> some View {
        ForEach(sections) { section in
            if sidebarSelectionStyle == "custom" {
                Button { sidebarSelection = section } label: { sidebarRowLabel(section) }
                    .buttonStyle(.plain)
                    .listRowBackground(sidebarRowBackground(for: section))
                    .listRowSeparator(.hidden)
            } else {
                sidebarRowLabel(section).tag(section)
            }
        }
    }

    // sidebarRowBackground：自定义模式用轻量底色标明当前位置。
    private func sidebarRowBackground(for section: SidebarSection) -> some View {
        let selected = sidebarSelection == section
        return RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(ThemeColor.color(from: themeColorHex).opacity(selected ? (colorScheme == .dark ? 0.32 : 0.13) : 0))
            .padding(.horizontal, 5).padding(.vertical, 2)
    }

    // sidebarRowLabel：自定义主题仅给图标上色，系统模式保留原生高亮。
    private func sidebarRowLabel(_ section: SidebarSection) -> some View {
        let selected = sidebarSelection == section
        let text = colorScheme == .dark ? Color.white : Color.black
        let accent = sidebarSelectionStyle == "custom" ? ThemeColor.color(from: themeColorHex) : text
        return HStack(spacing: 11) {
            Image(systemName: section.systemImage)
                .frame(width: 19)
                .foregroundStyle(selected ? accent : text.opacity(0.62))
            Text(section.rawValue)
                .fontWeight(selected ? .semibold : .regular)
                .foregroundStyle(text.opacity(0.90))
        }
        .frame(maxWidth: .infinity, minHeight: 33, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // apply：发现、画廊和大图详情共用用户选择的目标和适配方式。
    private func apply(_ item: MediaItem) {
        applyWallpaper(for: item, fitMode: displayTarget.fitMode, screenID: displayTarget.screenID)
    }

    // browse：从发现分区进入完整列表时携带对应媒体类型。
    private func browse(_ section: SidebarSection, type: MediaType?) {
        libraryCategory = LibraryCategory(type: type)
        sidebarSelection = section
    }

    @ViewBuilder
    private var contentColumn: some View {
        switch sidebarSelection {
        case .discover:
            DiscoverView(items: items, busy: changes.busy, onImport: { showingImporter = true },
                         onBrowse: browse, onApply: apply, onPreview: { preview = $0 }, previewOpen: preview != nil,
                         navigationInset: navigationInset)
        case .library, .favorites:
            LibraryView(selectionIDs: $selectionIDs, focusedItemID: $focusedItemID, searchText: $searchText,
                        category: $libraryCategory, showFavoritesOnly: $showFavoritesOnly,
                        favoritesPage: sidebarSelection == .favorites,
                        yunYuTarget: displayTarget,
                        yunYuService: catalog.service,
                        onImport: { showingImporter = true }, onApply: apply, onShowDetail: { preview = $0 })
                .id(sidebarSelection)
                .id(catalog.service.source)
        case .yunyu:
            YunYuGalleryView(service: catalog.service, onApply: apply,
                             target: displayTarget)
                .id(catalog.service.source)
        case .bing:
            BingWallpapersView(store: bingStore) // Bing 壁纸
        case .pexels:
            PexelsWallpapersView(store: pexelsStore) // Pexels 壁纸
        case .recent:
            WallpaperHistoryView(target: displayTarget, busy: changes.busy, onPreview: { preview = $0 }) { item, screenID in
                applyWallpaper(for: item, fitMode: displayTarget.fitMode, screenID: screenID)
            }
        case .rules:
            RulesView(selectedRuleID: $selectedRuleID) // 规则列表
        case .seasonalDecoration:
            SeasonalAtmosphereSettingsView() // 独立双栏季节装饰配置页
        }
    }

    @ViewBuilder
    private var detailColumn: some View {
        if let rule = selectedRule { RuleDetailView(rule: rule, albums: albums).padding() }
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
                Text(item.fileURL.lastPathComponent) // 文件名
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
    ContentView() // 预览内容
        .modelContainer(for: MediaItem.self, inMemory: true) // 使用内存模型
}

// MediaCard 移到 MediaComponents.swift

// TiledImageView 移到 MediaComponents.swift
