import SwiftUI
import SwiftData
import AppKit

/// 与主窗口共享屏幕选项。打开详情时再读取当前显示器，避免一直监听屏幕变化。
struct YunYuDisplayTarget {
    var screenID = "all"
    var fitMode: FitMode = .fill

    /// 与桌面合成器使用相同的像素口径，不能直接用 Retina 屏幕的逻辑点数选图。
    var pixelSizes: [CGSize] {
        NSScreen.screens.compactMap { screen in
            guard screenID == "all" || ScreenHelper.screenIdentifier(screen) == screenID else { return nil }
            return CGSize(width: screen.frame.width * screen.backingScaleFactor,
                          height: screen.frame.height * screen.backingScaleFactor)
        }
    }
}

/// 在线图库独立于本地发现页，只有进入后才加载当前栏目的公开数据。
struct YunYuGalleryView: View {
    let service: YunYuCatalogService
    let onApply: (MediaItem) -> Void
    var target = YunYuDisplayTarget()
    @State private var store = YunYuCatalogStore()

    var body: some View {
        YunYuGalleryContent(store: store, service: service, onApply: onApply, target: target)
    }
}

/// 浏览内容由同一状态源驱动，切换分区保留首页和已加载目录。
struct YunYuGalleryContent: View {
    let store: YunYuCatalogStore
    let service: YunYuCatalogService
    let onApply: (MediaItem) -> Void
    var target = YunYuDisplayTarget()
    @Query private var favorites: [YunYuFavorite]
    @State private var selection: YunYuPreview?
    @FocusState private var searching: Bool

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 650 ? 16 : 26
            let width = max(1, proxy.size.width - 2 * inset)
            VStack(spacing: 0) {
                header(compact: width < 425)
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        switch store.section {
                        case .home:
                            if let page = store.homepage {
                                YunYuRecommendations(page: page, service: service, width: width,
                                    height: proxy.size.height, open: { selection = YunYuPreview($0, in: page.featured + page.latest.items) }, navigate: navigate)
                            }
                        case .library:
                            filters
                            gallery(width: width)
                        case .collections:
                            topics(width: width)
                        }
                        footer
                    }
                    .padding(.horizontal, inset)
                    .padding(.bottom, 24)
                }
                .id(scrollIdentity)
            }
        }
        .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
        .navigationTitle("云屿图库")
        .task(id: store.revision) { await store.load(service) }
        .sheet(item: $selection) { preview in
            YunYuDetailView(selection: preview, service: service, onApply: onApply, target: target)
        }
    }

    /// 仅切换栏目或筛选时回到顶部，追加新页时保持滚动位置。
    private var scrollIdentity: String {
        [store.section.rawValue, store.topic?.id ?? "", store.filter.category ?? "",
         store.filter.order.rawValue, store.filter.term].joined(separator: "/")
    }

    /// 切换栏目后释放搜索焦点，当前作品详情由统一弹窗展示。
    private func navigate(_ section: YunYuSection, _ topic: YunYuGroup? = nil) {
        searching = false
        store.show(section, topic: topic)
    }

    /// 入口与搜索常驻，窄窗口将搜索移到第二行。
    @ViewBuilder
    private func header(compact: Bool) -> some View {
        let layout = compact ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            HStack(spacing: 20) {
                ForEach(YunYuSection.allCases, id: \.self) { tab in
                    let active = tab == store.section
                    Button { navigate(tab) } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 15, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? .primary : .secondary)
                            .fixedSize()
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) {
                                if active { Capsule().frame(width: 18, height: 2) }
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜索壁纸", text: Binding(get: { store.filter.keyword }, set: store.search))
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .onSubmit { searching = false }
                    if !store.filter.keyword.isEmpty {
                        Button("清空搜索", systemImage: "xmark.circle.fill") { store.search("") }
                            .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 11)
                .frame(maxWidth: compact ? .infinity : 218, minHeight: 31)
                .background(.primary.opacity(0.055), in: .capsule)
                .overlay { Capsule().strokeBorder(Color.accentColor.opacity(searching ? 0.65 : 0), lineWidth: 1) }
                Button("刷新", systemImage: "arrow.clockwise") { store.refresh() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(store.loading).help("刷新图库")
            }
        }
    }

    /// 分类横向滚动，排序始终留在右侧，关键词可与分类叠加。
    private var filters: some View {
        HStack(spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        category("全部", id: nil)
                        ForEach(store.categories) { group in
                            category(group.name, id: group.id).id(group.id)
                        }
                        if store.categoryCursor != nil {
                            Button("更多分类") { store.moreCategories() }
                                .buttonStyle(.borderless).disabled(store.loading)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onAppear {
                    if let id = store.filter.category { proxy.scrollTo(id, anchor: .center) }
                }
            }
            Menu {
                Picker("排序", selection: Binding(get: { store.filter.order }, set: store.sort)) {
                    Text("最新优先").tag(YunYuOrder.latest)
                    Text("最早优先").tag(YunYuOrder.oldest)
                }
            } label: {
                Label(store.filter.order == .latest ? "最新优先" : "最早优先", systemImage: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }

    /// 选中的分类采用主色反差，保留原生键盘焦点。
    private func category(_ title: String, id: String?) -> some View {
        let active = store.filter.category == id
        return Button { store.selectCategory(id) } label: {
            Text(title).lineLimit(1).padding(.horizontal, 13).padding(.vertical, 7)
                .foregroundStyle(active ? Color(nsColor: .windowBackgroundColor) : .primary)
                .background(.primary.opacity(active ? 1 : 0.06), in: .capsule)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }

    /// 作品网格复用于搜索和专题详情。
    private func gallery(width: CGFloat) -> some View {
        YunYuWorkGrid(works: store.items, service: service, width: width) { selection = YunYuPreview($0, in: store.items) }
    }

    /// 从专题卡片进入独立作品列表，返回时复用原目录。
    @ViewBuilder
    private func topics(width: CGFloat) -> some View {
        if let topic = store.topic {
            VStack(alignment: .leading, spacing: 8) {
                Button("全部专题", systemImage: "chevron.left") { navigate(.collections) }.buttonStyle(.borderless)
                HStack(alignment: .firstTextBaseline) {
                    Text(topic.name).font(.title.bold()).lineLimit(2)
                    Text("\(topic.count) 张").foregroundStyle(.secondary)
                }
                if let intro = topic.description, !intro.isEmpty {
                    Text(intro).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            gallery(width: width)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: min(width, 268)), spacing: 16)], spacing: 16) {
                ForEach(store.collections) { topic in
                    Button { navigate(.collections, topic) } label: {
                        YunYuTopicTile(topic: topic, service: service)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    /// 空结果与请求错误分开呈现，翻页失败不遮住已加载的壁纸。
    @ViewBuilder
    private var footer: some View {
        let empty = switch store.section {
        case .home: (store.homepage?.latest.items.isEmpty ?? true) && (store.homepage?.featured.isEmpty ?? true)
        case .library: store.items.isEmpty
        case .collections: store.topic == nil ? store.collections.isEmpty : store.items.isEmpty
        }
        VStack(spacing: 12) {
            if store.loading {
                ProgressView().controlSize(.small)
            } else if let failure = store.failure {
                Text(failure).foregroundStyle(.secondary)
                Button("重试") { store.retry() }
            } else if empty {
                if !store.filter.term.isEmpty {
                    ContentUnavailableView.search(text: store.filter.term)
                } else {
                    ContentUnavailableView(store.section == .collections ? "暂无专题" : "暂无桌面壁纸",
                                           systemImage: "photo.on.rectangle")
                }
            } else if store.canLoadMore {
                Button("加载更多") { store.more() }
            }
        }.frame(maxWidth: .infinity, minHeight: empty ? 230 : 0)
    }
}

/// 缩略图使用已有位图缓存，详情大图只保留在当前视图。
struct YunYuArtwork: View {
    let url: URL
    let service: YunYuCatalogService
    var poster: YunYuWork?
    var framing: CGFloat = 0.5
    var radius: CGFloat = 12
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if poster != nil {
                Color.secondary.opacity(0.09)
            } else {
                Color.secondary.opacity(0.09).aspectRatio(16.0 / 10, contentMode: .fit)
            }
        }
            .overlay {
                if let image {
                    if poster != nil {
                        GeometryReader { geometry in
                            let size = geometry.size
                            let scaled = size.width * image.size.height / max(image.size.width, 1)
                            let shift = max(0, scaled - size.height) * (0.5 - framing)
                            Image(nsImage: image).resizable().scaledToFill()
                                .frame(width: size.width, height: size.height)
                                .offset(y: shift)
                        }
                    } else {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    }
                } else if failed {
                    Image(systemName: "photo.badge.exclamationmark").font(.title).foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .clipShape(.rect(cornerRadius: radius))
            .task(id: url) { await load() }
            .onDisappear { image = nil }
    }

    /// 将后台解码的像素直接交给 AppKit，缓存可以按实际行宽计费。
    static func picture(_ result: CGImage) -> NSImage {
        let bitmap = NSBitmapImageRep(cgImage: result)
        let picture = NSImage(size: bitmap.size)
        picture.addRepresentation(bitmap)
        return picture
    }

    /// 网格、详情占位和相邻预取共享同一份缩略图。缓存清理期间的旧请求不会回写。
    static func thumbnail(_ url: URL, service: YunYuCatalogService, prefetch: Bool = false) async throws -> NSImage {
        try Task.checkCancellation()
        let cache = ThumbnailCache.shared
        let key = "yunyu|" + url.absoluteString
        if let cached = cache.image(forKey: key) { return cached }
        let revision = cache.revision
        let result = try await service.artwork(url, pixels: 640, prefetch: prefetch)
        try Task.checkCancellation()
        let picture = picture(result)
        if revision == cache.revision { cache.setImage(picture, forKey: key) }
        return picture
    }

    /// 主图优先读取预览，复用已有缩略图作过渡，避免快速切换时显示上一张图。
    private func load() async {
        image = ThumbnailCache.shared.image(forKey: "yunyu|" + url.absoluteString)
        failed = false
        do {
            if let poster, let previewURL = try? await service.posterURL(for: poster),
               let result = try? await service.artwork(previewURL, pixels: 1600) {
                try Task.checkCancellation()
                image = Self.picture(result)
            } else {
                image = try await Self.thumbnail(url, service: service)
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
