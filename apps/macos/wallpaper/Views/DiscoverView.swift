import SwiftUI
import SwiftData

// MediaItem：发现与图库共用文件名及标签搜索规则。
extension MediaItem {
    // matchesGallerySearch：按本地语言比较，空搜索显示全部内容。
    func matchesGallerySearch(_ query: String) -> Bool {
        query.isEmpty || fileURL.lastPathComponent.localizedStandardContains(query) || tags.localizedStandardContains(query)
    }
}

// GalleryPreview：固定打开时的列表顺序，浏览中修改收藏不会导致索引错位。
struct GalleryPreview: Identifiable {
    let id: UUID
    let items: [MediaItem]
    let index: Int
    let startsOnDesktop: Bool

    // init：缺失或已被过滤的项目不能打开空白预览。
    init?(item: MediaItem, in items: [MediaItem], desktop: Bool = false) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return nil }
        id = item.id
        self.items = items
        self.index = index
        startsOnDesktop = desktop
    }
}

// DiscoverView：首页从本地素材取景，视频只读取封面，不轮播、不在后台请求在线来源。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @State private var featuredID: UUID?
    @State private var search = ""
    let items: [MediaItem]
    let busy: Bool
    let onImport: () -> Void
    let onBrowse: (ContentView.SidebarSection, MediaType?) -> Void
    let onApply: (MediaItem) -> Void
    let onPreview: (GalleryPreview) -> Void

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 600 ? 16 : 26
            let width = max(1, proxy.size.width - inset * 2)
            let height = min(450, max(275, width * 0.425))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    if !search.isEmpty {
                        let results = items.filter { $0.matchesGallerySearch(search) }
                        if results.isEmpty {
                            ContentUnavailableView.search(text: search).frame(minHeight: height)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 228), spacing: 14)], spacing: 14) {
                                cards(results, limit: results.count)
                            }
                        }
                    } else if !items.isEmpty {
                        let id = featuredID ?? CurrentWallpaperStore.shared.currentItemID
                        let index = items.firstIndex { $0.id == id } ?? 0
                        feature(at: index, compact: width < 560)
                            .frame(height: height)
                            .clipShape(.rect(cornerRadius: 19))
                        shelf("最近添加", items, width: width) { onBrowse(.library, nil) }
                        shelf("我的收藏", items.filter(\.isFavorite), width: width) { onBrowse(.favorites, nil) }
                        shelf("动态壁纸", items.filter { $0.type == .video }, width: width) { onBrowse(.library, .video) }
                    } else {
                        welcome.frame(height: height).clipShape(.rect(cornerRadius: 19))
                    }
                    if search.isEmpty && items.count < 4 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("在线探索").font(.title2.bold())
                            let columns = width < 432 ? 1 : (width >= 700 && YunYuCatalogService.configured != nil ? 3 : 2)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), spacing: 16) {
                                if YunYuCatalogService.configured != nil { source(.yunyu, palette: .sunset) }
                                source(.bing, palette: .ocean)
                                source(.pexels, palette: .desert)
                            }
                        }
                    }
                }
                .padding(.horizontal, inset).padding(.top, 12).padding(.bottom, 32)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("发现")
        .searchable(text: $search, prompt: "搜索本地壁纸")
        .toolbar {
            Button("导入壁纸", systemImage: "plus", action: onImport).help("导入壁纸")
        }
        .onChange(of: CurrentWallpaperStore.shared.currentItemID) { featuredID = $1 }
        .onChange(of: items.first?.id) { _, newID in featuredID = newID }
    }

    // feature：点击大图进入完整预览，手动换图不影响正在使用的系统壁纸。
    private func feature(at index: Int, compact: Bool) -> some View {
        let item = items[index]
        let active = CurrentWallpaperStore.shared.currentItemID == item.id
        return ZStack {
            Button {
                if let preview = GalleryPreview(item: item, in: items) { onPreview(preview) }
            } label: {
                MediaThumbnailView(item: item, maximumPixelSize: 1024)
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.12), .black.opacity(0.76)],
                                            startPoint: .top, endPoint: .bottom))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览\(item.fileURL.lastPathComponent)")
            .contextMenu {
                Button("模拟桌面") {
                    if let preview = GalleryPreview(item: item, in: items, desktop: true) { onPreview(preview) }
                }
                Button("设为壁纸") { onApply(item) }.disabled(busy)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(active ? "当前壁纸" : (item.type == .video ? "动态壁纸" : "精选壁纸"))
                        .font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.34), in: Capsule())
                    Spacer()
                    Button {
                        item.isFavorite.toggle()
                        try? context.save()
                    } label: {
                        Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                            .foregroundStyle(item.isFavorite ? Color.pink : .white)
                            .frame(width: 36, height: 36).background(.black.opacity(0.34), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏")
                }
                Spacer()
                Text(item.fileURL.deletingPathExtension().lastPathComponent)
                    .font(.system(size: compact ? 24 : 34, weight: .semibold)).lineLimit(1)
                    .allowsHitTesting(false)
                HStack(spacing: 12) {
                    Button {
                        if active {
                            if let preview = GalleryPreview(item: item, in: items) { onPreview(preview) }
                        } else { onApply(item) }
                    } label: {
                        Label(active ? "预览" : "设为壁纸", systemImage: active ? "arrow.up.left.and.arrow.down.right" : "display")
                            .font(.headline).padding(.horizontal, 16).frame(height: 35)
                            .foregroundStyle(.black).background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain).disabled(busy)
                    if !compact, let w = item.width, let h = item.height {
                        Text(verbatim: "\(Int(w)) × \(Int(h))").font(.callout).foregroundStyle(.white.opacity(0.8))
                    }
                    Spacer()
                    if items.count > 1 {
                        if !compact { Text("\(index + 1) / \(items.count)").font(.callout.monospacedDigit()) }
                        stepButton(-1, index)
                        stepButton(1, index)
                    }
                }
            }
            .foregroundStyle(.white).padding(compact ? 16 : 26)
        }
    }

    // stepButton：按当前本地顺序循环浏览，不创建定时器。
    private func stepButton(_ step: Int, _ index: Int) -> some View {
        Button {
            featuredID = items[(index + step + items.count) % items.count].id
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.body.bold()).frame(width: 34, height: 34)
                .background(.white.opacity(0.20), in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(step < 0 ? "上一张" : "下一张")
    }

    // shelf：只生成首行封面，进入预览后可以连续浏览完整分区。
    @ViewBuilder
    private func shelf(_ title: String, _ collection: [MediaItem], width: CGFloat, open: @escaping () -> Void) -> some View {
        if !collection.isEmpty {
            let count = min(5, max(1, Int((width + 14) / 246)))
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(title).font(.title2.bold())
                    Spacer()
                    Button(action: open) {
                        HStack(spacing: 5) {
                            Text("查看全部")
                            Image(systemName: "chevron.right").font(.caption)
                        }
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: count)) {
                    cards(collection, limit: count)
                }
            }
        }
    }

    // cards：分区展示指定数量，搜索页延迟渲染完整结果集。
    private func cards(_ collection: [MediaItem], limit: Int) -> some View {
        ForEach(collection.prefix(limit), id: \.id) { item in
            Button {
                if let preview = GalleryPreview(item: item, in: collection) { onPreview(preview) }
            } label: {
                MediaCard(item: item, isSelected: false, isGalleryStyle: true)
            }
            .buttonStyle(.plain).accessibilityLabel(item.fileURL.lastPathComponent)
        }
    }

    private var welcome: some View {
        DiscoveryLandscape(palette: .sunset)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("发现壁纸").font(.largeTitle.bold()).foregroundStyle(.white)
                    Button(action: onImport) {
                        Label("导入壁纸", systemImage: "plus").font(.headline)
                            .padding(.horizontal, 18).frame(height: 36)
                            .foregroundStyle(.black).background(.white, in: Capsule())
                    }.buttonStyle(.plain)
                }.padding(28)
            }
    }

    // source：离线可见的来源入口，只在进入来源后加载远程内容。
    private func source(_ section: ContentView.SidebarSection, palette: DiscoveryLandscape.Palette) -> some View {
        Button { onBrowse(section, nil) } label: {
            DiscoveryLandscape(palette: palette)
                .frame(height: 150).clipShape(.rect(cornerRadius: 14))
                .overlay(alignment: .bottomLeading) {
                    HStack {
                        Text(section.rawValue).font(.title3.bold())
                        Spacer()
                        Image(systemName: "arrow.up.right")
                    }.padding(18).foregroundStyle(.white)
                }
        }.buttonStyle(.plain)
    }
}
