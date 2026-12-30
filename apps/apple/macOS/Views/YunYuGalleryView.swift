import SwiftUI
import SwiftData
import AppKit

/// 图库和在线收藏独立发出手动重试信号，成功的图片不重新下载。
extension EnvironmentValues {
    @Entry var yunYuArtworkRetry = 0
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
    @State private var artworkRetry = 0

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 650 ? 16 : 26
            let width = max(1, proxy.size.width - 2 * inset)
            VStack(spacing: 0) {
                header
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
        .environment(\.yunYuArtworkRetry, artworkRetry)
        .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
        .navigationTitle("云屿图库")
        .searchable(text: Binding(get: { store.filter.keyword }, set: store.search), prompt: "搜索壁纸")
        .toolbar {
            Button(store.failure == nil ? "刷新" : "重试", systemImage: "arrow.clockwise", action: reload)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.loading).help(store.failure == nil ? "刷新图库" : "重试上次请求")
        }
        .task(id: store.revision) { await store.load(service) }
        .sheet(item: $selection) { preview in
            YunYuDetailView(selection: preview, service: service, onApply: onApply, target: target)
        }
    }

    /// 断网后优先续接失败的分页，普通刷新保留搜索条件；同时唤醒未加载成功的图片。
    private func reload() {
        guard !store.loading else { return }
        artworkRetry += 1
        if store.failure != nil { store.retry() } else { store.refresh() }
    }

    /// 仅切换栏目或筛选时回到顶部，追加新页时保持滚动位置。
    private var scrollIdentity: String {
        [store.section.rawValue, store.topic?.id ?? "", store.filter.category ?? "",
         store.filter.order.rawValue, store.filter.term].joined(separator: "/")
    }

    /// 当前作品详情由统一弹窗展示。
    private func navigate(_ section: YunYuSection, _ topic: YunYuGroup? = nil) {
        store.show(section, topic: topic)
    }

    /// 使用系统分段选择器切换栏目，把搜索和刷新交给窗口工具栏。
    private var header: some View {
        Picker("图库栏目", selection: Binding(get: { store.section }, set: { navigate($0) })) {
            ForEach(YunYuSection.allCases, id: \.self) { tab in
                Text(tab.rawValue).tag(tab)
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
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
                Button("重试", action: reload)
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
    @Environment(\.yunYuArtworkRetry) private var retry
    @State private var attempt = 0

    /// 同一地址也能发起新请求，切换作品或离屏时由 SwiftUI 取消旧任务。
    private struct Request: Equatable {
        let url: URL
        let attempt: Int
    }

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
            .onChange(of: retry) {
                if failed { attempt += 1 }
            }
            .task(id: Request(url: url, attempt: attempt)) { await load() }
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
                try Task.checkCancellation()
                let fallback = try await Self.thumbnail(url, service: service)
                try Task.checkCancellation()
                image = fallback
                // 主图降级为缩略图时仍允许网络恢复后重试高清海报。
                failed = poster != nil
            }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
