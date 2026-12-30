import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据

// AlbumsView：相册列表
struct AlbumsView: View {
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Query(sort: \Album.name, order: .forward) private var albums: [Album] // 相册列表

    let onImport: () -> Void
    @State private var selectedAlbumID: UUID?
    @State private var showingCreate = false
    @State private var newAlbumName = ""

    var body: some View {
        Group {
            if let album = albums.first(where: { $0.id == selectedAlbumID }) {
                AlbumDetailView(album: album, onBack: { selectedAlbumID = nil }, onImport: onImport)
                    .id(album.id)
            } else {
                overview
                    .toolbar {
                        Button("新建相册", systemImage: "plus", action: beginCreation)
                            .help("新建相册")
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("新建相册", isPresented: $showingCreate) {
            TextField("相册名称", text: $newAlbumName)
            Button("创建", action: createAlbum)
                .disabled(newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("取消", role: .cancel) { }
        }
    }

    /// 相册与壁纸共用内容区，打开相册时原地进入详情。
    @ViewBuilder
    private var overview: some View {
        if albums.isEmpty {
            ContentUnavailableView {
                Label("还没有相册", systemImage: "rectangle.stack")
            } actions: {
                Button("新建相册", action: beginCreation)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 16)], spacing: 20) {
                    ForEach(albums) { album in
                        Button { selectedAlbumID = album.id } label: {
                            AlbumCard(album: album)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("删除相册", role: .destructive) { modelContext.delete(album) }
                        }
                    }
                }
                .padding(20)
            }
        }
    }

    /// 工具栏和空状态共用创建入口，取消后不沿用上次输入。
    private func beginCreation() {
        newAlbumName = ""
        showingCreate = true
    }

    private func createAlbum() { // 创建相册
        let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines) // 去空格
        guard !name.isEmpty else { return } // 不能为空
        let album = Album(name: name) // 新建相册
        modelContext.insert(album) // 保存
        selectedAlbumID = album.id // 选中
    }
}

/// 相册封面复用画廊的异步静态缩略图，避免在主线程读取原图。
private struct AlbumCard: View {
    let album: Album

    var body: some View {
        VStack(spacing: 8) {
            Rectangle()
                .fill(.quaternary)
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    if let item = album.items.first {
                        MediaThumbnailView(item: item)
                    } else {
                        Image(systemName: "rectangle.stack").font(.title).foregroundStyle(.secondary)
                    }
                }
                .clipShape(.rect(cornerRadius: 10))
            HStack {
                Text(album.name).font(.headline).lineLimit(1)
                Spacer()
                Text("\(album.items.count) 项").foregroundStyle(.secondary).fixedSize()
            }
        }
        .contentShape(.rect)
    }
}

// AlbumDetailView：相册详情
struct AlbumDetailView: View {
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Query(sort: \MediaItem.createdAt, order: .reverse) private var allItems: [MediaItem] // 所有素材

    let album: Album // 当前相册
    let onBack: () -> Void
    let onImport: () -> Void

    @State private var showingAddSheet = false // 是否显示添加素材
    @State private var selectedItemIDs = Set<UUID>() // 选择的素材 ID
    @State private var viewMode: ViewMode = .grid // 视图模式

    private let columns = [GridItem(.adaptive(minimum: 200), spacing: 16)]

    private enum ViewMode: String { // 视图模式
        case grid // 网格
        case list // 列表
    }

    var body: some View { // 主体
        VStack(alignment: .leading, spacing: 8) { // 垂直布局
            headerBar // 顶部栏
            contentSection // 内容区
        }
        .toolbar {
            Picker("视图", selection: $viewMode) {
                Label("网格", systemImage: "square.grid.2x2").tag(ViewMode.grid)
                Label("列表", systemImage: "list.bullet").tag(ViewMode.list)
            }
            .pickerStyle(.segmented).labelStyle(.iconOnly)
            Button(addTitle, systemImage: "plus", action: beginAdding)
                .help(addTitle)
        }
        .sheet(isPresented: $showingAddSheet) { // 添加素材弹窗
            NavigationStack { // 导航
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(allItems) { item in
                            MediaCard(item: item, isSelected: selectedItemIDs.contains(item.id))
                                .onTapGesture {
                                    if selectedItemIDs.contains(item.id) {
                                        selectedItemIDs.remove(item.id)
                                    } else {
                                        selectedItemIDs.insert(item.id)
                                    }
                                }
                        }
                    }
                    .padding()
                }
                .navigationTitle("选择素材") // 标题
                .toolbar { // 工具栏
                    ToolbarItemGroup(placement: .automatic) {
                        Text("已选 \(selectedItemIDs.count)")
                            .foregroundStyle(.secondary)
                        Menu("更多") {
                            Button("全选") {
                                selectedItemIDs = Set(allItems.map { $0.id })
                            }
                            Button("清空选择") {
                                selectedItemIDs.removeAll()
                            }
                        }
                        Button("取消") { // 取消
                            showingAddSheet = false // 关闭
                        }
                        Button("添加") { // 添加
                            addSelectedItems() // 添加
                            showingAddSheet = false // 关闭
                        }
                    }
                }
            }
            .frame(minWidth: 520, minHeight: 420) // 弹窗尺寸
        }
    }

    /// 还没有本地素材时先打开导入器，避免进入空的素材选择器。
    private var addTitle: String { allItems.isEmpty ? "导入素材" : "添加素材" }

    /// 本地导入与添加到相册分开执行，避免自动改变相册关联。
    private func beginAdding() {
        guard !allItems.isEmpty else { onImport(); return }
        selectedItemIDs.removeAll()
        showingAddSheet = true
    }

    /// 详情在分类栏下方显示返回入口，保留原来的画廊宽度。
    private var headerBar: some View {
        HStack(spacing: 10) {
            Button("相册", systemImage: "chevron.left", action: onBack)
                .buttonStyle(.link)
                .help("返回相册列表")
            Text(album.name).font(.headline).lineLimit(1)
            Text("\(album.items.count) 项").foregroundStyle(.secondary).fixedSize()
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }

    @ViewBuilder
    private var contentSection: some View { // 内容区
        if album.items.isEmpty {
            ContentUnavailableView {
                Label("相册为空", systemImage: "rectangle.stack")
            } actions: {
                Button(addTitle, action: beginAdding)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            switch viewMode {
            case .grid:
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) { // 网格列表
                        ForEach(album.items) { item in
                            MediaCard(item: item, isSelected: false)
                                .contextMenu {
                                    Button("移出相册", role: .destructive) {
                                        removeFromAlbum(item)
                                    }
                                }
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 20) // 左右留白
                }
            case .list:
                List {
                    ForEach(album.items) { item in
                        HStack(spacing: 12) {
                            ThumbnailView(item: item)
                                .frame(width: 48, height: 36)
                                .clipShape(.rect(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.fileURL.lastPathComponent)
                                    .lineLimit(1)
                                Text(item.type == .video ? "视频" : "图片")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if item.isFavorite {
                                Image(systemName: "heart.fill")
                                    .foregroundStyle(.red)
                            }
                        }
                        .contextMenu {
                            Button("移出相册", role: .destructive) {
                                removeFromAlbum(item)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .background(Color.clear)
            }
        }
    }

    private func removeFromAlbum(_ item: MediaItem) {
        if let index = album.items.firstIndex(where: { $0.id == item.id }) {
            album.items.remove(at: index)
            try? modelContext.save()
        }
    }

    private func addSelectedItems() {
        let selected = allItems.filter { selectedItemIDs.contains($0.id) }
        for item in selected {
            if !album.items.contains(where: { $0.id == item.id }) {
                album.items.append(item)
            }
        }
        try? modelContext.save()
    }
}
