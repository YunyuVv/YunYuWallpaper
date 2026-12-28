import AppKit // NSEvent
import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据

// LibraryView：素材库列表与筛选
struct LibraryView: View {
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Query(sort: \MediaItem.createdAt, order: .reverse) private var items: [MediaItem] // 素材列表

    @Binding var selectionIDs: Set<UUID> // 选中素材 ID 集合
    @Binding var focusedItemID: UUID? // 当前详情素材
    @Binding var searchText: String // 搜索文本
    @Binding var filterType: MediaType? // 类型筛选
    @Binding var showFavoritesOnly: Bool // 仅收藏

    let favoritesPage: Bool
    let onImport: () -> Void // 导入回调
    let onApply: (MediaItem) -> Void // 设置壁纸回调
    let onShowDetail: (GalleryPreview) -> Void // 打开详情页回调
    @State private var showingTagEditor = false // 是否显示标签弹窗
    @State private var tagInput = "" // 标签输入
    @State private var viewMode: ViewMode = .grid // 视图模式
    @State private var activeWallpaperID: UUID? // 当前使用中的壁纸
    @State private var deleteAlertMessage: String? // 删除失败提示

    // ViewMode：视图模式
    private enum ViewMode: String { // 可选类型
        case grid // 网格
        case list // 列表
    }

    // 基准单元宽度
    private let cardMinWidth: CGFloat = 245

    var body: some View { // 主体
        Group {
            if filteredItems.isEmpty {
                emptyContent
            } else if viewMode == .grid { // 网格模式
                gridContent // 网格内容
            } else { // 列表模式
                listContent // 列表内容
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { // 进入时刷新当前壁纸
            refreshActiveWallpaper() // 更新状态
        }
        .onReceive(NotificationCenter.default.publisher(for: .currentWallpaperDidChange)) { _ in // 监听壁纸变化
            refreshActiveWallpaper() // 更新状态
        }
        .onChange(of: searchText) { selectionIDs.removeAll() }
        .onChange(of: filterType) { selectionIDs.removeAll() }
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
        .navigationTitle(favoritesPage ? "收藏" : "我的壁纸")
        .onKeyPress(.space) {
            guard let item = filteredItems.first(where: { $0.id == focusedItemID }) else { return .ignored }
            openPreview(item)
            return .handled
        }
        .searchable(text: $searchText, prompt: "搜索文件名/标签") // 搜索框
        .toolbar { // 工具栏
            Button { // 导入按钮
                onImport() // 触发导入
            } label: {
                Label("导入素材", systemImage: "plus") // 文案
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
                } label: {
                    Label("批量操作", systemImage: "square.grid.3x3") // 文案
                }
            }

            Menu { // 筛选菜单
                Button { // 所有类型
                    filterType = nil // 清空筛选
                } label: {
                    filterMenuLabel("全部类型", selected: filterType == nil) // 文案
                }
                Button { // 仅图片
                    filterType = .image // 过滤图片
                } label: {
                    filterMenuLabel("图片", selected: filterType == .image) // 文案
                }
                Button { // 仅视频
                    filterType = .video // 过滤视频
                } label: {
                    filterMenuLabel("视频", selected: filterType == .video) // 文案
                }
                if !favoritesPage {
                    Divider()
                    Button { // 仅收藏
                        showFavoritesOnly.toggle()
                    } label: { filterMenuLabel("收藏", selected: showFavoritesOnly) }
                }
            } label: {
                Label("筛选", systemImage: "line.3.horizontal.decrease.circle") // 图标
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
        .alert("删除失败", isPresented: Binding( // 删除失败弹窗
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
                    ForEach(filteredItems) { item in
                        MediaCardButton( // 素材卡片按钮
                            item: item, // 素材
                            isSelected: selectionIDs.contains(item.id), // 选中态
                            isActive: isActiveWallpaper(item), // 使用中态
                            minWidth: min(cardMinWidth, max(1, geometry.size.width - 40)), // 最小宽度
                            onSelect: { handleSelection(item) }, // 选择回调
                            onApply: { onApply(item) }, // 设置壁纸
                            onShowDetail: { openPreview(item) }, // 打开详情页
                            onDelete: { deleteItem(item) }, // 删除
                            onToggleFavorite: { // 收藏切换
                                item.isFavorite.toggle() // 切换
                                try? modelContext.save() // 保存
                            }
                        )
                    }
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .background(Color.clear) // 透明背景
    }

    private var listContent: some View { // 列表内容
        List(selection: $selectionIDs) {
            ForEach(filteredItems) { item in
                MediaRow( // 列表行
                    item: item, // 素材
                    isActive: isActiveWallpaper(item) // 使用中态
                )
                    .tag(item.id)
            }
            .onDelete(perform: deleteItems)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .scrollIndicators(.hidden)
        .padding(.horizontal, 12)
    }

    private var filteredItems: [MediaItem] { // 过滤结果
        items.filter { item in // 过滤逻辑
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

    private func filterMenuLabel(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            if selected {
                Image(systemName: "checkmark")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 120)
    }

    private func deleteItems(offsets: IndexSet) { // 删除
        for index in offsets { // 遍历
            deleteItem(filteredItems[index]) // 删除对象
        }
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
        activeWallpaperID = CurrentWallpaperStore.shared.currentItemID // 更新 ID
    }

    private func isActiveWallpaper(_ item: MediaItem) -> Bool { // 是否使用中
        activeWallpaperID == item.id // 判断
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
        ContentUnavailableView {
            Label(favoritesPage && !items.contains(where: \.isFavorite) ? "还没有收藏" : (items.isEmpty ? "还没有壁纸" : "没有匹配的壁纸"), systemImage: favoritesPage ? "heart" : "photo.on.rectangle")
        } actions: {
            if items.isEmpty {
                Button("导入素材", action: onImport)
            } else if !searchText.isEmpty || filterType != nil || showFavoritesOnly {
                Button("清除筛选") { searchText = ""; filterType = nil; showFavoritesOnly = false }
            }
        }
    }

    private func deleteItem(_ item: MediaItem) { // 删除素材与文件
        do {
            try MediaAccessService.withResolvedURL(for: item) { url in
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                    LogCenter.log("[删除] 删除文件成功：\(url.lastPathComponent)")
                } else {
                    LogCenter.log("[删除] 文件不存在：\(url.lastPathComponent)", level: .warning)
                }
            }
            let name = item.fileURL.lastPathComponent
            VideoWallpaperService.shared.stopIfUsing(item.id)
            modelContext.delete(item)
            try? modelContext.save()
            LogCenter.log("[删除] 从素材库移除记录：\(name)")
        } catch {
            LogCenter.log("[删除] 删除文件失败：\(error.localizedDescription)", level: .error)
            deleteAlertMessage = "删除失败，可手动打开文件夹删除。\n路径：\(item.fileURL.path)"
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
            Button("删除", role: .destructive) { // 删除
                onDelete() // 删除
            }
        }
    }
}
