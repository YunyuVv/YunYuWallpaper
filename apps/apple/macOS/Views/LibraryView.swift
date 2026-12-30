import AppKit // NSEvent
import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据

/// 发现页的跳转和画廊的分段控件共用同一分类，避免切换后仍按旧类型过滤。
enum LibraryCategory: String, CaseIterable {
    case all = "全部壁纸", image = "图片", video = "视频", albums = "相册"

    /// 从发现页进入时，按对应分区选中媒体分类。
    init(type: MediaType?) {
        switch type {
        case .image: self = .image
        case .video: self = .video
        case nil: self = .all
        }
    }

    /// 相册有独立内容区，只有图片和视频需要按媒体类型筛选。
    var mediaType: MediaType? {
        switch self {
        case .image: .image
        case .video: .video
        case .all, .albums: nil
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
    @State private var scope = FavoriteScope.all

    /// 来源只控制收藏页的显示，不改变素材库的选择和搜索规则。
    private enum FavoriteScope: String, CaseIterable {
        case all = "全部", local = "本地", online = "在线"
    }

    /// 只展示当前图库保存的作品，避免调试环境和正式环境互相访问。
    private var onlineWorks: [YunYuWork] {
        guard favoritesPage, scope != .local, let yunYuService else { return [] }
        return onlineFavorites.compactMap { favorite in
            guard favorite.source == yunYuService.source, favorite.matches(searchText, type: filterType) else { return nil }
            return favorite.work
        }
    }

    let onImport: () -> Void // 导入回调
    let onApply: (MediaItem) -> Void // 设置壁纸回调
    let onShowDetail: (GalleryPreview) -> Void // 打开详情页回调
    @State private var showingTagEditor = false // 是否显示标签弹窗
    @State private var tagInput = "" // 标签输入
    @State private var viewMode: ViewMode = .grid // 视图模式
    @State private var activeWallpaperIDs: Set<UUID> = []
    @State private var pendingRemoval: MediaRemoval.Plan?
    private let removal = MediaRemoval()
    @State private var deleteAlertMessage: String? // 删除失败提示

    // ViewMode：视图模式
    private enum ViewMode: String { // 可选类型
        case grid // 网格
        case list // 列表
    }

    // 基准单元宽度
    private let cardMinWidth: CGFloat = 245

    var body: some View { // 主体
        VStack(alignment: .leading, spacing: 0) {
            // 分段栏固定在顶部，空状态仅在余下空间居中。
            Group {
                if !favoritesPage {
                    Picker("壁纸分类", selection: $category) {
                        ForEach(LibraryCategory.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } else if yunYuService != nil {
                    Picker("收藏来源", selection: $scope) {
                        ForEach(FavoriteScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)

            if !favoritesPage && category == .albums {
                AlbumsView(onImport: onImport)
            } else {
                mediaContent
            }
        }
        .navigationTitle(favoritesPage ? "收藏" : "我的壁纸")
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: category) { selectionIDs.removeAll(); focusedItemID = nil }
        .onChange(of: scope) { selectionIDs.removeAll(); focusedItemID = nil }
    }

    /// 搜索、批量操作和空格预览只作用于当前可见的媒体列表。
    private var mediaContent: some View {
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
        .environment(\.yunYuArtworkRetry, artworkRetry)
        .environment(\.yunYuFavoriteKeys, favoritesPage ? Set(onlineFavorites.map(\.key)) : [])
        .sheet(item: $onlineSelection) { preview in
            if let yunYuService {
                YunYuDetailView(selection: preview, service: yunYuService, onApply: onApply, target: yunYuTarget)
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
        .onChange(of: searchText) { selectionIDs.removeAll() }
        .onChange(of: showFavoritesOnly) { selectionIDs.removeAll() }
        .onChange(of: selectionIDs) { _, newValue in // 同步详情选择
            if newValue.isEmpty {
                focusedItemID = nil
            } else if newValue.count == 1 {
                focusedItemID = newValue.first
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
        .searchable(text: $searchText, prompt: favoritesPage ? "搜索收藏" : "搜索文件名/标签") // 搜索框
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
            Picker("视图", selection: $viewMode) {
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
        .alert("无法移除壁纸", isPresented: Binding(
            get: { deleteAlertMessage != nil },
            set: { _ in deleteAlertMessage = nil }
        )) {
            Button("好") { deleteAlertMessage = nil }
        } message: {
            Text(deleteAlertMessage ?? "")
        }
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
                            minWidth: min(cardMinWidth, max(1, geometry.size.width - 40)), // 最小宽度
                            onSelect: { handleSelection(item) }, // 选择回调
                            onApply: { onApply(item) }, // 设置壁纸
                            onShowDetail: { openPreview(item) }, // 打开详情页
                            onDelete: { confirmRemoval(for: item) },
                            onToggleFavorite: { // 收藏切换
                                item.isFavorite.toggle() // 切换
                                try? modelContext.save() // 保存
                            }
                        )
                    }
                }
                .padding(20)
            }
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
                        .selectionDisabled()
                }
            }
            ForEach(filteredItems) { item in
                MediaRow( // 列表行
                    item: item, // 素材
                    isActive: isActiveWallpaper(item) // 使用中态
                )
                    .tag(item.id)
                    .contextMenu {
                        Button("移除…", role: .destructive) { confirmRemoval(for: item) }
                    }
            }
            .onDelete(perform: deleteItems)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .scrollIndicators(.hidden)
        .padding(.horizontal, 12)
    }

    private var filteredItems: [MediaItem] { // 过滤结果
        if favoritesPage && scope == .online { return [] }
        return items.filter { item in // 过滤逻辑
            if let filterType { // 类型过滤
                if item.type != filterType { return false } // 不匹配
            }
            if favoritesPage || showFavoritesOnly { // 仅收藏
                if !item.isFavorite { return false } // 非收藏
            }
            return item.matchesGallerySearch(searchText)
        }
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
        for item in selectedItems { // 遍历
            item.isFavorite = value // 设置
        }
        try? modelContext.save() // 保存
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
        let count = max(Int((usableWidth + 16) / (cardMinWidth + 16)), 1)
        return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
    }

    // emptyContent：没有素材时提供导入入口，筛选无结果时可直接清除条件。
    private var emptyContent: some View {
        let emptyCategory = !favoritesPage && searchText.isEmpty && !showFavoritesOnly
        return ContentUnavailableView {
            if favoritesPage && searchText.isEmpty && filterType == nil {
                Label(scope == .online ? "还没有在线收藏" : (scope == .local ? "还没有本地收藏" : "还没有收藏"),
                      systemImage: "heart")
            } else if emptyCategory {
                switch category {
                case .image: Label("还没有图片壁纸", systemImage: "photo")
                case .video: Label("还没有视频壁纸", systemImage: "film")
                case .all, .albums: Label("还没有壁纸", systemImage: "photo.on.rectangle")
                }
            } else {
                Label("没有匹配的壁纸", systemImage: "photo.on.rectangle")
            }
        } actions: {
            if emptyCategory {
                Button("导入素材", action: onImport)
            } else if !searchText.isEmpty || filterType != nil || showFavoritesOnly {
                Button("清除筛选") {
                    searchText = ""
                    showFavoritesOnly = false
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
    @FocusState private var isFocused: Bool // 键盘聚焦时同样显示名称和快捷操作
    let item: MediaItem // 素材
    let isSelected: Bool // 选中态
    let isActive: Bool // 使用中态
    let minWidth: CGFloat // 最小宽度
    let onSelect: () -> Void // 选择回调
    let onApply: () -> Void // 设置壁纸
    let onShowDetail: () -> Void // 打开详情页
    let onDelete: () -> Void // 删除
    let onToggleFavorite: () -> Void // 收藏切换

    var body: some View { // 主体
        Button {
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
            .frame(minWidth: minWidth) // 最小宽度
        }
        .buttonStyle(.plain)
        .focusable()
        .focused($isFocused)
        .onKeyPress(.space) { onShowDetail(); return .handled }
        .focusEffectDisabled()
        .accessibilityLabel(item.fileURL.lastPathComponent)
        .accessibilityValue(isActive ? "使用中" : isSelected ? "已选中" : "")
        .simultaneousGesture( // 双击快速设置
            TapGesture(count: 2).onEnded {
                onApply()
            }
        )
        .contextMenu {
            Button("设为壁纸") { // 设置壁纸
                onApply() // 执行
            }
            Button("详情", action: onShowDetail)
            Button(item.isFavorite ? "取消收藏" : "标记收藏") { // 收藏
                onToggleFavorite() // 切换
            }
            Button("移除…", role: .destructive) { // 删除
                onDelete() // 删除
            }
        }
    }
}
