import AppKit // NSEvent
import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据

/// 发现页的跳转和画廊的分段控件共用同一分类，避免切换后仍按旧类型过滤。
enum LibraryCategory: String, CaseIterable {
    case all = "全部壁纸", image = "图片", video = "视频"

    /// 从发现页进入时，按对应分区选中媒体分类。
    init(type: MediaType?) {
        switch type {
        case .image: self = .image
        case .video: self = .video
        case nil: self = .all
        }
    }

    /// 全部壁纸不限制媒体类型，图片和视频按类型筛选。
    var mediaType: MediaType? {
        switch self {
        case .image: .image
        case .video: .video
        case .all: nil
        }
    }
}

/// 图库、本地库和收藏共用列数偏好。窄窗口保留按钮和标题需要的最小空间。
struct WallpaperGridMenu: View {
    @AppStorage("wallpaperGridColumns") private var columns = 0

    /// 0 代表沿用各页面原有的自动排版，显式列数只在宽度足够时生效。
    static func count(width: CGFloat, spacing: CGFloat, preferred: Int, automatic: CGFloat) -> Int {
        let custom = (3...6).contains(preferred)
        let minimum = custom ? CGFloat(168) : automatic
        let capacity = max(1, Int((max(0, width) + spacing) / (minimum + spacing)))
        return custom ? min(preferred, capacity) : capacity
    }

    var body: some View {
        Menu {
            Picker("每行壁纸", selection: $columns) {
                Text("自动").tag(0)
                ForEach(3...6, id: \.self) { count in
                    Text("每行 \(count) 张").tag(count)
                }
            }
        } label: {
            Label("缩略图大小", systemImage: "rectangle.grid.3x2")
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize().help("缩略图大小")
    }
}

/// 使用素材库已保存的像素信息进行组合筛选，滚动和切换筛选时不打开文件。
struct LibraryDimensions: Equatable {
    /// 正方形作品单独归类，避免同时被计入横屏和竖屏。
    enum Orientation: String, CaseIterable {
        case all = "不限方向", landscape = "横屏", portrait = "竖屏", square = "方形"
    }

    var orientation = Orientation.all
    var minimumShortSide = 0
    var active: Bool { orientation != .all || minimumShortSide > 0 }

    /// 用短边判断清晰度，让横屏、竖屏和超宽屏使用相同标准。未知尺寸仅在无限制时保留。
    func matches(_ item: MediaItem) -> Bool {
        guard active else { return true }
        guard let w = item.width, let h = item.height, w.isFinite, h.isFinite, w > 0, h > 0,
              min(w, h) >= Double(minimumShortSide) else { return false }
        switch orientation {
        case .all: return true
        case .landscape: return w > h
        case .portrait: return w < h
        case .square: return w == h
        }
    }
}

// LibraryView：素材库列表与筛选
struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Query(sort: \MediaItem.createdAt, order: .reverse) private var items: [MediaItem] // 素材列表

    @Binding var selectionIDs: Set<UUID> // 选中素材 ID 集合
    @Binding var focusedItemID: UUID? // 当前详情素材
    @Binding var searchText: String // 搜索文本
    @Binding var category: LibraryCategory
    private var filterType: MediaType? { category.mediaType }
    @Binding var showFavoritesOnly: Bool // 仅收藏

    let favoritesPage: Bool
    var yunYuTarget = YunYuDisplayTarget()
    var yunYuService: YunYuCatalogService?
    @Query(sort: \YunYuFavorite.addedAt, order: .reverse) private var onlineFavorites: [YunYuFavorite]
    @State private var onlineSelection: YunYuPreview?
    @State private var artworkRetry = 0
    private var scope: FavoriteScope { page.scope }

    /// 来源只控制收藏页的显示，不改变素材库的选择和搜索规则。
    enum FavoriteScope: String, CaseIterable {
        case all = "全部", local = "本地", online = "在线"
    }

    /// 只展示当前图库保存的作品，避免调试环境和正式环境互相访问。
    private var onlineWorks: [YunYuWork] {
        guard favoritesPage, scope != .local, let yunYuService else { return [] }
        let visibleLocal = scope == .all ? Set(filteredItems.compactMap(\.catalogKey)) : []
        return onlineFavorites.compactMap { favorite in
            guard !visibleLocal.contains(favorite.key) else { return nil }
            guard favorite.source == yunYuService.source, favorite.matches(searchText, type: filterType) else { return nil }
            return favorite.work
        }
    }

    let onImport: () -> Void // 导入回调
    let onApply: (MediaItem) -> Void // 设置壁纸回调
    let onShowDetail: (GalleryPreview) -> Void // 打开详情页回调
    @State private var showingTagEditor = false // 是否显示标签弹窗
    @State private var tagInput = "" // 标签输入
    @State var page = BrowserPage()
    private var viewMode: ViewMode { page.viewMode }
    @State private var activeWallpaperIDs: Set<UUID> = []
    @State private var pendingRemoval: MediaRemoval.Plan?
    private let removal = MediaRemoval()
    @State private var favoriteFailed = false
    @State private var deleteAlertMessage: String? // 删除失败提示

    // ViewMode：视图模式
    enum ViewMode: String { // 可选类型
        case grid // 网格
        case list // 列表
    }

    @AppStorage("wallpaperGridColumns") private var preferredColumns = 0
    @State private var dimensions = LibraryDimensions()

    /// 本地筛选独立于在线分类，没有可信尺寸的在线卡片不参加过滤。
    private var dimensionsMenu: some View {
        Menu {
            Picker("方向", selection: $dimensions.orientation) {
                ForEach(LibraryDimensions.Orientation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Divider()
            Picker("分辨率", selection: $dimensions.minimumShortSide) {
                Text("不限分辨率").tag(0)
                Text("短边 ≥ 1080 px").tag(1080)
                Text("短边 ≥ 1440 px").tag(1440)
                Text("短边 ≥ 2160 px").tag(2160)
            }
            Divider()
            Button("重置筛选") { dimensions = LibraryDimensions() }.disabled(!dimensions.active)
        } label: {
            Label("方向和分辨率", systemImage: dimensions.active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                .foregroundStyle(dimensions.active ? Color.accentColor : .secondary)
        }
        .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden)
        .fixedSize().help("方向和分辨率")
    }

    var body: some View { // 主体
        VStack(alignment: .leading, spacing: 0) {
            // 分段栏固定在顶部，空状态仅在余下空间居中。
            Group {
                if !favoritesPage {
                    Picker("壁纸分类", selection: $category) {
                        ForEach(LibraryCategory.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } else if yunYuService != nil {
                    Picker("收藏来源", selection: $page.scope) {
                        ForEach(FavoriteScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                HStack(spacing: 12) {
                    if !favoritesPage { dimensionsMenu }
                    if viewMode == .grid { WallpaperGridMenu() }
                }
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)

            mediaContent.wallpaperSearch(text: $searchText, prompt: favoritesPage ? "搜索收藏" : "搜索文件名/标签")
        }
        .navigationTitle(favoritesPage ? "收藏" : "我的壁纸")
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: dimensions) { selectionIDs.removeAll(); focusedItemID = nil }
        .onChange(of: category) { selectionIDs.removeAll(); focusedItemID = nil }
        .onChange(of: scope) { selectionIDs.removeAll(); focusedItemID = nil }
    }

    /// 搜索、批量操作和空格预览只作用于当前可见的媒体列表。
    private var mediaList: some View {
        VStack(spacing: 0) {
            if filteredItems.isEmpty && onlineWorks.isEmpty {
                emptyContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewMode == .grid { // 网格模式
                gridContent // 网格内容
            } else { // 列表模式
                listContent // 列表内容
            }
        }
        .environment(\.browserPage, page)
        .environment(\.preferDynamic, filterType == .video)
        .environment(\.yunYuArtworkRetry, artworkRetry)
        .environment(\.yunYuFavoriteKeys, favoritesPage ? Set(onlineFavorites.map(\.key)) : [])
        .sheet(item: $onlineSelection) { preview in
            if let yunYuService {
                YunYuDetailView(selection: preview, service: yunYuService, onApply: onApply, target: yunYuTarget, preferVideo: filterType == .video)
            }
        }
        .onAppear { // 进入时刷新当前壁纸
            refreshActiveWallpaper() // 更新状态
        }
        .onReceive(NotificationCenter.default.publisher(for: .currentWallpaperDidChange)) { _ in // 监听壁纸变化
            refreshActiveWallpaper() // 更新状态
        }
        .onReceive(NotificationCenter.default.publisher(for: VideoWallpaperService.stateDidChange)) { _ in refreshActiveWallpaper() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refreshActiveWallpaper() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshActiveWallpaper() }
        .onChange(of: page.highlighted) {
            if let id = page.highlighted, UUID(uuidString: id) == nil { selectionIDs.removeAll() }
        }
        .onChange(of: searchText) { selectionIDs.removeAll() }
        .onChange(of: showFavoritesOnly) { selectionIDs.removeAll() }
        .onChange(of: selectionIDs) { _, newValue in // 同步详情选择
            if newValue.isEmpty {
                focusedItemID = nil
            } else if newValue.count == 1 {
                focusedItemID = newValue.first
                page.highlighted = newValue.first?.uuidString
            } else if let current = focusedItemID, newValue.contains(current) {
                // 保留当前焦点
            } else {
                focusedItemID = newValue.first
            }
        }
        .onKeyPress(.space) {
            guard let item = filteredItems.first(where: { $0.id == focusedItemID }) else { return .ignored }
            openPreview(item)
            return .handled
        }
    }

    private var mediaContent: some View {
        mediaList
        .toolbar { // 工具栏
            Button { // 导入按钮
                onImport() // 触发导入
            } label: {
                Label("导入素材", systemImage: "plus") // 文案
            }.keyboardShortcut("o", modifiers: .command)

            if favoritesPage && !onlineWorks.isEmpty {
                Button("重试加载封面", systemImage: "arrow.clockwise") { artworkRetry += 1 }
                    .keyboardShortcut("r", modifiers: .command).help("重试加载在线收藏封面")
            }
            Picker("视图", selection: $page.viewMode) {
                Label("网格", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                Label("列表", systemImage: "list.bullet").tag(ViewMode.list)
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly)

            if !selectionIDs.isEmpty { // 有选择时显示批量操作
                Menu { // 批量操作菜单
                    Button("标记收藏") { // 收藏
                        applyFavorite(true) // 应用
                    }
                    Button("取消收藏") { // 取消收藏
                        applyFavorite(false) // 应用
                    }
                    Menu("评分") { // 评分子菜单
                        ForEach(0..<6, id: \.self) { value in // 0-5
                            Button("评分 \(value)") { // 设置评分
                                applyRating(value) // 应用评分
                            }
                        }
                    }
                    Button("设置标签...") { // 设置标签
                        showingTagEditor = true // 打开弹窗
                    }
                    Button("清空标签") { // 清空标签
                        applyTags("") // 清空
                    }
                    Divider()
                    Button("移除所选壁纸…", role: .destructive) { confirmRemoval(selectedItems) }
                } label: {
                    Label("批量操作", systemImage: "square.grid.3x3") // 文案
                }
            }

            if favoritesPage {
                Menu {
                    Picker("类型", selection: $category) {
                        Text("全部类型").tag(LibraryCategory.all)
                        Text("图片").tag(LibraryCategory.image)
                        Text("视频").tag(LibraryCategory.video)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("筛选", systemImage: "line.3.horizontal.decrease.circle")
                }
            } else {
                Toggle("仅显示收藏", systemImage: "heart", isOn: $showFavoritesOnly)
                    .toggleStyle(.button)
                    .help("仅显示收藏")
            }
        }
        .alert("设置标签", isPresented: $showingTagEditor) { // 标签弹窗
            TextField("标签（逗号分隔）", text: $tagInput) // 输入框
            Button("应用") { // 应用
                applyTags(tagInput) // 应用标签
                tagInput = "" // 清空
            }
            Button("取消", role: .cancel) { } // 取消
        } message: {
            Text("将标签应用到已选择素材") // 提示
        }
        .alert("移除 \(pendingRemoval?.ids.count ?? 0) 项壁纸？", isPresented: Binding(
            get: { pendingRemoval != nil },
            set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { plan in
            Button("仅从素材库移除", role: .destructive) { remove(plan, trash: false) }
            if plan.canTrash {
                Button("移到废纸篓", role: .destructive) { remove(plan, trash: true) }
            }
            Button("取消", role: .cancel) {}
        } message: { plan in
            Text(plan.canTrash ? "仅移除记录会保留文件。移到废纸篓会同时移除记录和本地副本。" : "只移除记录，保留文件。")
        }
        .alert("无法保存收藏", isPresented: $favoriteFailed) { Button("好", role: .cancel) {} }
        .alert("无法移除壁纸", isPresented: Binding(
            get: { deleteAlertMessage != nil },
            set: { _ in deleteAlertMessage = nil }
        )) {
            Button("好") { deleteAlertMessage = nil }
        } message: {
            Text(deleteAlertMessage ?? "")
        }
    }

    /// 过滤器和展示方式共同决定当前位置，切换筛选时清理旧焦点。
    private var scrollKey: String {
        [category.rawValue, scope.rawValue, viewMode.rawValue, String(showFavoritesOnly), dimensions.orientation.rawValue, String(dimensions.minimumShortSide), searchText].joined(separator: "/")
    }

    /// 同一网格内可从在线作品连续移动到本地文件。
    private func move(_ step: Int) -> KeyPress.Result {
        let ids = onlineWorks.map { "work:" + $0.id } + filteredItems.map { $0.id.uuidString }
        guard let next = page.neighbor(ids, step: step) else { return .handled }
        page.move(to: next)
        if let id = UUID(uuidString: next) {
            selectionIDs = [id]
            focusedItemID = id
        } else { selectionIDs.removeAll() }
        return .handled
    }

    private var gridContent: some View { // 网格内容
        GeometryReader { geometry in
            let columns = gridColumns(for: geometry.size.width) // 计算列数
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    if let yunYuService {
                        ForEach(onlineWorks) { work in
                            YunYuWorkTile(work: work, service: yunYuService, galleryStyle: true) { onlineSelection = YunYuPreview($0, in: onlineWorks) }
                        }
                    }
                    ForEach(filteredItems) { item in
                        MediaCardButton( // 素材卡片按钮
                            item: item, // 素材
                            isSelected: selectionIDs.contains(item.id), // 选中态
                            isActive: isActiveWallpaper(item), // 使用中态
                            onSelect: { page.highlighted = item.id.uuidString; handleSelection(item) }, // 选择回调
                            onApply: { onApply(item) }, // 设置壁纸
                            onShowDetail: { openPreview(item) }, // 打开详情页
                            onDelete: { confirmRemoval(for: item) },
                            onToggleFavorite: { // 收藏切换
                                toggleFavorite(item)
                            }
                        )
                        .id(item.id.uuidString)
                    }
                }
                .scrollTargetLayout()
                .padding(20)
            }
            .modifier(BrowserScroll(page: page, key: scrollKey))
            .onKeyPress(.leftArrow) { move(-1) }
            .onKeyPress(.rightArrow) { move(1) }
            // 和发现页一样，网格以外层宽度计算列数，滚动时保持卡片可用宽度不变。
            .scrollIndicators(.never, axes: .vertical)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(Color.clear) // 透明背景
    }

    private var listContent: some View { // 列表内容
        List(selection: $selectionIDs) {
            if let yunYuService {
                ForEach(onlineWorks) { work in
                    YunYuFavoriteRow(work: work, service: yunYuService) { onlineSelection = YunYuPreview($0, in: onlineWorks) }
                        .id("work:" + work.id)
                        .selectionDisabled()
                }
            }
            ForEach(filteredItems) { item in
                MediaRow( // 列表行
                    item: item, // 素材
                    isActive: isActiveWallpaper(item) // 使用中态
                )
                    .tag(item.id)
                    .id(item.id.uuidString)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { openPreview(item) })
                    .contextMenu {
                        Button("预览") { openPreview(item) }
                        Button("设为壁纸") { onApply(item) }
                        Button(item.isFavorite ? "取消收藏" : "收藏") { toggleFavorite(item) }
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
                        Button("移除…", role: .destructive) { confirmRemoval(for: item) }
                    }
            }
            .onDelete(perform: deleteItems)
        }
        .modifier(BrowserScroll(page: page, key: scrollKey))
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .scrollIndicators(.hidden)
        .padding(.horizontal, 12)
    }

    private var filteredItems: [MediaItem] { // 过滤结果
        if favoritesPage && scope == .online { return [] }
        let matches = items.filter { item in // 过滤逻辑
            if let filterType { // 类型过滤
                if item.type != filterType { return false } // 不匹配
            }
            if favoritesPage || showFavoritesOnly { // 仅收藏
                if !item.isFavorite { return false } // 非收藏
            }
            return dimensions.matches(item) && item.matchesGallerySearch(searchText)
        }
        return favoritesPage && scope == .all ? DesktopFavorites.distinct(matches) : matches
    }

    // openPreview：沿用当前搜索和筛选顺序，方向键不会跳到其他分区。
    private func openPreview(_ item: MediaItem) {
        guard let selection = GalleryPreview(item: item, in: filteredItems) else { return }
        focusedItemID = item.id
        selectionIDs = [item.id]
        onShowDetail(selection)
    }

    private func deleteItems(offsets: IndexSet) { // 删除
        let visible = filteredItems
        confirmRemoval(offsets.compactMap { visible.indices.contains($0) ? visible[$0] : nil })
    }

    private var selectedItems: [MediaItem] { // 选中素材
        filteredItems.filter { selectionIDs.contains($0.id) } // 过滤选中
    }

    private func applyFavorite(_ value: Bool) { // 批量收藏
        do { try DesktopFavorites.set(selectedItems, value: value, context: modelContext) }
        catch { favoriteFailed = true }
    }

    /// 单项收藏与详情和菜单栏共用持久化逻辑。
    private func toggleFavorite(_ item: MediaItem) {
        do { try DiscoverySample.toggleFavorite(item, in: modelContext) }
        catch { favoriteFailed = true }
    }

    private func applyRating(_ value: Int) { // 批量评分
        for item in selectedItems { // 遍历
            item.rating = value // 设置评分
        }
        try? modelContext.save() // 保存
    }

    private func applyTags(_ tags: String) { // 批量标签
        for item in selectedItems { // 遍历
            item.tags = tags // 设置标签
        }
        try? modelContext.save() // 保存
    }

    private func refreshActiveWallpaper() { // 刷新当前壁纸
        activeWallpaperIDs = Set(DesktopSummary.read(items: items).compactMap(\.itemID))
    }

    private func isActiveWallpaper(_ item: MediaItem) -> Bool { // 是否使用中
        activeWallpaperIDs.contains(item.id)
    }

    private func handleSelection(_ item: MediaItem) {
        if NSEvent.modifierFlags.contains(.command) {
            // Command+Click: 切换当前项选中状态
            if selectionIDs.contains(item.id) {
                selectionIDs.remove(item.id)
            } else {
                selectionIDs.insert(item.id)
                focusedItemID = item.id
            }
        } else {
            // 普通点击: 单选
            selectionIDs = [item.id]
            focusedItemID = item.id
        }
    }

    private func gridColumns(for width: CGFloat) -> [GridItem] {
        let usableWidth = max(width - 40, 0)
        let count = WallpaperGridMenu.count(width: usableWidth, spacing: 16, preferred: preferredColumns, automatic: 245)
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
    }

    // emptyContent：没有素材时提供导入入口，筛选无结果时可直接清除条件。
    private var emptyContent: some View {
        let emptyCategory = !favoritesPage && searchText.isEmpty && !showFavoritesOnly && !dimensions.active
        return ContentUnavailableView {
            if favoritesPage && searchText.isEmpty && filterType == nil {
                Label(scope == .online ? "还没有在线收藏" : (scope == .local ? "还没有本地收藏" : "还没有收藏"),
                      systemImage: "heart")
            } else if emptyCategory {
                switch category {
                case .image: Label("还没有图片壁纸", systemImage: "photo")
                case .video: Label("还没有视频壁纸", systemImage: "film")
                case .all: Label("还没有壁纸", systemImage: "photo.on.rectangle")
                }
            } else {
                Label("没有匹配的壁纸", systemImage: "photo.on.rectangle")
            }
        } actions: {
            if emptyCategory {
                Button("导入素材", action: onImport)
            } else if !searchText.isEmpty || filterType != nil || showFavoritesOnly || dimensions.active {
                Button("清除筛选") {
                    searchText = ""
                    showFavoritesOnly = false
                    dimensions = LibraryDimensions()
                    if favoritesPage { category = .all }
                }
            }
        }
    }

    /// 右击已选中的一项时处理整组选中项，右击其他项只处理该项。
    private func confirmRemoval(for item: MediaItem) {
        confirmRemoval(selectionIDs.contains(item.id) ? selectedItems : [item])
    }

    /// 列表、画廊与批量菜单使用同一份待确认选择。
    private func confirmRemoval(_ items: [MediaItem]) {
        guard !items.isEmpty else { return }
        do { pendingRemoval = try removal.plan(Set(items.map(\.id)), in: modelContext) }
        catch { deleteAlertMessage = error.localizedDescription }
    }

    /// 确认后再核验当前桌面和文件，只在成功时清除对应选择。
    private func remove(_ plan: MediaRemoval.Plan, trash: Bool) {
        do {
            try removal.perform(plan, trash: trash, in: modelContext)
            selectionIDs.subtract(plan.ids)
        } catch {
            LogCenter.log("[素材] 移除失败：\(error.localizedDescription)", level: .error)
            deleteAlertMessage = error.localizedDescription
        }
    }
}

// MediaCardButton：素材卡片按钮（拆分复杂度）
private struct MediaCardButton: View { // 子视图
    @Environment(\.browserPage) private var page
    @FocusState private var isFocused: Bool // 键盘聚焦时同样显示名称和快捷操作
    let item: MediaItem // 素材
    let isSelected: Bool // 选中态
    let isActive: Bool // 使用中态
    let onSelect: () -> Void // 选择回调
    let onApply: () -> Void // 设置壁纸
    let onShowDetail: () -> Void // 打开详情页
    let onDelete: () -> Void // 删除
    let onToggleFavorite: () -> Void // 收藏切换

    var body: some View { // 主体
        Button {
            isFocused = true
            onSelect() // 选择
        } label: {
            MediaCard( // 卡片
                item: item, // 素材
                isSelected: isSelected, // 选中态
                isActive: isActive, // 使用中态
                isGalleryStyle: true, // 画廊样式
                onApply: onApply, // 快捷设置
                onShowDetail: { _ in onShowDetail() }, // 快捷详情
                onToggleFavorite: onToggleFavorite, // 快捷收藏
                isKeyboardFocused: isFocused
            )
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($isFocused)
        .onChange(of: page?.keyboardTarget, initial: true) {
            if page?.keyboardTarget == item.id.uuidString { isFocused = true }
        }
        .onKeyPress(.space) { onShowDetail(); return .handled }
        .focusEffectDisabled()
        .accessibilityLabel(item.discoveryTitle)
        .accessibilityValue(isActive ? "使用中" : isSelected ? "已选中" : "")
        .simultaneousGesture(TapGesture(count: 2).onEnded { onShowDetail() })
        .contextMenu {
            Button("设为壁纸") { // 设置壁纸
                onApply() // 执行
            }
            Button("大图预览", action: onShowDetail)
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
            Button(item.isFavorite ? "取消收藏" : "标记收藏") { // 收藏
                onToggleFavorite() // 切换
            }
            Button("移除…", role: .destructive) { // 删除
                onDelete() // 删除
            }
        }
    }
}
