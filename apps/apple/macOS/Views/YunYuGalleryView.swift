import SwiftUI
import SwiftData
import AppKit

/// 图库和在线收藏独立发出手动重试信号，成功的图片不重新下载。
extension EnvironmentValues {
    @Entry var yunYuArtworkRetry = 0
}

/// 在线图库与发现共用公开接口缓存，单独维护列表和筛选状态。
struct YunYuGalleryView: View {
    let service: YunYuCatalogService
    let onApply: (MediaItem) -> Void
    var target = YunYuDisplayTarget()
    var initialType: MediaType?
    @State var page = BrowserPage()
    private var store: YunYuCatalogStore { page.store }

    var body: some View {
        YunYuGalleryContent(store: store, service: service, onApply: onApply, target: target, mediaType: initialType, page: page)
            .onAppear {
                if initialType != nil && store.revision == 0 { store.show(.library) }
            }
    }
}

extension YunYuWork {
    /// 推荐大图与辅助功能使用相同的媒体说明。
    var mediaLabel: String {
        if hasVideo && hasImage { return "图片和动态壁纸" }
        return hasVideo ? "动态壁纸" : "图片壁纸"
    }

    /// 按当前设备真正提供的成品筛选。视频的封面不算图片壁纸，双版本作品两边都能找到。
    func matches(_ type: MediaType) -> Bool {
        type == .image ? hasImage : hasVideo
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
    @State var mediaType: MediaType?
    @State var page = BrowserPage()
    @State private var skippedPages = 0
    @Namespace private var tabHighlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 三种媒体视图共用已加载目录，切换时不重新请求列表，连续预览也沿用可见顺序。
    private var visibleWorks: [YunYuWork] {
        guard store.section == .library, let mediaType else { return store.items }
        return store.items.filter { $0.matches(mediaType) }
    }

    var body: some View {
        let works = visibleWorks
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 650 ? 16 : 26
            let width = max(1, proxy.size.width - 2 * inset)
            VStack(spacing: 0) {
                header(width: width)
                    .padding(.horizontal, inset)
                    .padding(.top, 12)
                    .padding(.bottom, 16)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        switch store.section {
                        case .home:
                            if let page = store.homepage {
                                YunYuRecommendations(page: page, service: service, width: width,
                                    height: proxy.size.height, open: { selection = YunYuPreview($0, in: page.featured + page.latest.items) }, navigate: navigate)
                            }
                        case .library:
                            gallery(works, width: width)
                        case .collections:
                            topics(width: width)
                        }
                        footer(emptyList: works.isEmpty)
                    }
                    .padding(.horizontal, inset)
                    .padding(.bottom, 24)
                }
                .modifier(BrowserScroll(page: page, key: scrollIdentity))
                .scrollIndicators(.never, axes: .vertical)
            }
        }
        .environment(\.browserPage, page)
        .environment(\.preferDynamic, mediaType == .video)
        .onChange(of: mediaType) { page.mediaType = mediaType }
        .environment(\.yunYuArtworkRetry, artworkRetry)
        .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
        .navigationTitle("云屿图库")
        .wallpaperSearch(text: Binding(get: { store.filter.keyword }, set: { store.search($0) }), prompt: "搜索壁纸")
        .onChange(of: scrollIdentity) { skippedPages = 0 }
        .toolbar {
            Button(store.failure == nil ? "刷新" : "重试", systemImage: "arrow.clockwise", action: reload)
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.loading).help(store.failure == nil ? "刷新图库" : "重试上次请求")
        }
        .task(id: store.revision) { await store.load(service) }
        .sheet(item: $selection) { preview in
            YunYuDetailView(selection: preview, service: service, onApply: onApply, target: target,
                            preferVideo: mediaType == .video)
        }
    }

    /// 断网后优先续接失败的分页，普通刷新保留搜索条件；同时唤醒未加载成功的图片。
    private func reload() {
        guard !store.loading else { return }
        artworkRetry += 1
        skippedPages = 0
        if store.failure != nil { store.retry() } else { store.refresh() }
    }

    /// 仅切换栏目或筛选时回到顶部，追加新页时保持滚动位置。
    private var scrollIdentity: String {
        [store.section.rawValue, mediaType?.rawValue ?? "", store.topic?.id ?? "", store.filter.category ?? "",
         store.filter.order.rawValue, store.filter.term].joined(separator: "/")
    }

    /// 推荐和专题有各自的编排，离开作品列表时解除媒体筛选。
    private func navigate(_ section: YunYuSection, _ topic: YunYuGroup? = nil) {
        mediaType = nil
        store.show(section, topic: topic)
    }

    /// 宽窗只占一行，窄窗让分类和排序换行，保留五个栏目的直接入口。
    private func header(width: CGFloat) -> some View {
        let narrow = width < 704
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                HStack(spacing: width < 430 ? 14 : 23) {
                    tab("推荐", .home)
                    tab("全部壁纸", .library, compactTitle: "全部", narrow: width < 430)
                    tab("图片壁纸", .library, type: .image, compactTitle: "图片", narrow: width < 430)
                    tab("动态壁纸", .library, type: .video, compactTitle: "动态", narrow: width < 430)
                    tab("专题", .collections)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("图库栏目")
                Spacer(minLength: 0)
                if !narrow && store.section == .library { filters }
            }
            if narrow && store.section == .library {
                filters
            }
        }
    }

    /// 切换图片、动态和全部只改变可见作品，保留分类、关键词、排序与分页进度。
    private func tab(_ title: String, _ section: YunYuSection, type: MediaType? = nil,
                     compactTitle: String? = nil, narrow: Bool = false) -> some View {
        let selected = store.section == section && mediaType == type
        return Button {
            guard !selected else { return }
            if store.section != section { navigate(section) }
            mediaType = type
        } label: {
            Text(narrow ? compactTitle ?? title : title)
                .font(.system(size: 15, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
                .frame(height: 34)
                .overlay(alignment: .bottom) {
                    if selected {
                        Capsule().fill(.tint).frame(width: 21, height: 3)
                            .matchedGeometryEffect(id: "tab", in: tabHighlight)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
    }

    /// 低频筛选收进原生菜单，保留选中分类名和加载后续分类的能力。
    private var filters: some View {
        let selected = store.categories.first { $0.id == store.filter.category }?.name ?? "全部分类"
        return HStack(spacing: 14) {
            WallpaperGridMenu()
            Menu {
                category("全部分类", id: nil)
                ForEach(store.categories) { group in
                    category(group.name, id: group.id)
                }
                if store.categoryCursor != nil {
                    Divider()
                    Button("更多分类") { store.moreCategories() }.disabled(store.loading)
                }
            } label: {
                Label(selected, systemImage: "square.grid.2x2")
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: 132, alignment: .trailing)
            .help(selected)
            Menu {
                Picker("排序", selection: Binding(get: { store.filter.order }, set: { store.sort($0) })) {
                    Text("最新优先").tag(YunYuOrder.latest)
                    Text("最早优先").tag(YunYuOrder.oldest)
                }
            } label: {
                Label(store.filter.order == .latest ? "最新优先" : "最早优先", systemImage: "arrow.up.arrow.down")
            }
            .fixedSize()
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .tint(.secondary)
        .font(.callout.weight(.medium))
        .labelStyle(.titleAndIcon)
        .fixedSize(horizontal: true, vertical: false)
    }

    /// 目录按页追加，保留选中状态且不依赖可选值选择器的隐式标签。
    private func category(_ name: String, id: String?) -> some View {
        Button {
            store.selectCategory(id)
        } label: {
            if store.filter.category == id {
                Label(name, systemImage: "checkmark")
            } else {
                Text(name)
            }
        }
    }

    /// 网格和预览共用过滤后的数组，空结果不占据额外一行。
    @ViewBuilder
    private func gallery(_ works: [YunYuWork], width: CGFloat) -> some View {
        if !works.isEmpty {
            YunYuWorkGrid(works: works, service: service, width: width) { selection = YunYuPreview($0, in: works) }
        }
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
            gallery(store.items, width: width)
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
    private func footer(emptyList: Bool) -> some View {
        let empty = switch store.section {
        case .home: (store.homepage?.latest.items.isEmpty ?? true) && (store.homepage?.featured.isEmpty ?? true)
        case .library: emptyList
        case .collections: store.topic == nil ? store.collections.isEmpty : store.items.isEmpty
        }
        return VStack(spacing: 12) {
            if store.loading {
                ProgressView().controlSize(.small)
            } else if let failure = store.failure {
                Text(failure).foregroundStyle(.secondary)
                Button("重试", action: reload)
            } else if store.canLoadMore {
                // 服务端按混合媒体分页。首屏无匹配时最多补查两页，仍有游标时保留手动续查。
                Button(empty ? "继续查找" : "加载更多") { store.more() }
                    .task(id: store.revision) {
                        guard empty, mediaType != nil, skippedPages < 2, !Task.isCancelled else { return }
                        skippedPages += 1
                        store.more()
                    }
            } else if empty {
                if !store.filter.term.isEmpty {
                    ContentUnavailableView.search(text: store.filter.term)
                } else if let mediaType {
                    ContentUnavailableView(mediaType == .video ? "暂无动态壁纸" : "暂无图片壁纸",
                                           systemImage: mediaType == .video ? "film" : "photo")
                } else {
                    ContentUnavailableView(store.section == .collections ? "暂无专题" : "暂无桌面壁纸",
                                           systemImage: "photo.on.rectangle")
                }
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
    var onUnavailable: (() -> Void)?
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
            if !Task.isCancelled {
                failed = true
                if image == nil { onUnavailable?() }
            }
        }
    }
}
