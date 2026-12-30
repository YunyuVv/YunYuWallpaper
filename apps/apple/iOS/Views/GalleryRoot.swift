import SwiftData
import SwiftUI

/// 窄窗口底栏和宽窗口侧栏共享浏览状态，窗口变窄时不会发起错误的手机请求。
struct GalleryRoot: View {
    @State private var gallery = MobileGallery()
    @State private var visibility = NavigationSplitViewVisibility.all
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var selected: Binding<GalleryArea> {
        Binding(get: { gallery.area }, set: { gallery.show($0) })
    }

    var body: some View {
        @Bindable var gallery = gallery
        let browser = gallery.browser
        let service = gallery.service
        Group {
            if sizeClass == .regular {
                NavigationSplitView(columnVisibility: $visibility) {
                    List(GalleryArea.allCases, selection: Binding<GalleryArea?>(
                        get: { gallery.area }, set: { if let area = $0 { gallery.show(area) } }
                    )) { area in
                        NavigationLink(value: area) { Label(area.rawValue, systemImage: area.icon) }
                    }
                    .navigationTitle("云屿壁纸")
                    .navigationSplitViewColumnWidth(min: 180, ideal: 224, max: 290)
                } detail: {
                    NavigationStack { GalleryPage() }
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                TabView(selection: selected) {
                    ForEach(GalleryArea.allCases) { area in
                        Tab(area.rawValue, systemImage: area.icon, value: area) {
                            NavigationStack {
                                if area == gallery.area { GalleryPage() }
                            }
                        }
                    }
                }
            }
        }
        .task(id: RequestKey(target: service.target, revision: browser.revision)) {
            await browser.load(service)
        }
        .fullScreenCover(item: $gallery.selection) { selection in
            WorkViewer(selection: selection)
        }
        .alert("无法更新收藏", isPresented: $gallery.favoriteError) {
            Button("好", role: .cancel) {}
        }
        .environment(gallery)
    }

    /// 不同设备各有独立的请求序号，连续切换目标时也要取消前一任务。
    private struct RequestKey: Equatable {
        let target: YunYuTarget
        let revision: Int
    }
}

/// 作品区域统一负责导航、收藏查询和重试。底栏切换时请求仍由外层宿主管理。
struct GalleryPage: View {
    @Environment(MobileGallery.self) private var gallery
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Query(sort: \YunYuFavorite.addedAt, order: .reverse) private var favorites: [YunYuFavorite]
    private var browser: YunYuCatalogStore { gallery.browser }
    private var title: String {
        switch gallery.area {
        case .home: sizeClass == .regular ? "推荐" : "云屿图库"
        case .collections: browser.topic?.name ?? "专题"
        default: gallery.area.rawValue
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if gallery.area == .favorites {
                    FavoriteSections(favorites: favorites)
                } else {
                    content
                    if let failure = browser.failure {
                        StatusRow(text: failure, action: "重试", retry: browser.retry)
                    } else if browser.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 56)
                    } else if browser.canLoadMore {
                        Button("加载更多", action: browser.more)
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Color(.systemGroupedBackground))
        .scrollDismissesKeyboard(.immediately)
        .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
        .navigationTitle(title)
        .toolbar {
            if gallery.area == .collections, browser.topic != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("返回专题", systemImage: "chevron.left") { browser.show(.collections) }
                }
            }
            if gallery.area != .favorites {
                ToolbarItem(placement: .topBarTrailing) { TargetMenu() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("刷新", systemImage: "arrow.clockwise", action: browser.refresh)
                        .disabled(browser.loading)
                }
            }
        }
    }

    /// 空目录和请求失败分开处理，离线快照在重试期间也保持可用。
    @ViewBuilder private var content: some View {
        switch gallery.area {
        case .home:
            if let page = browser.homepage {
                HomeFeed(page: page)
            }
        case .library:
            FilterBar()
            results
        case .collections:
            if browser.topic != nil {
                results
            } else if browser.collections.isEmpty {
                if !browser.loading && browser.failure == nil { EmptyCatalog(label: "专题") }
            } else {
                ForEach(browser.collections) { topic in
                    Button {
                        browser.show(.collections, topic: topic)
                    } label: {
                        TopicCell(topic: topic)
                    }
                    .buttonStyle(.plain)
                }
            }
        case .favorites:
            EmptyView()
        }
    }

    /// 搜索无结果时只重置筛选条件，禁止将请求静默转向其他设备。
    @ViewBuilder private var results: some View {
        if !browser.items.isEmpty {
            WorkGrid(works: browser.items, service: gallery.service)
        } else if !browser.loading && browser.failure == nil {
            if browser.filter.category != nil || !browser.filter.term.isEmpty {
                StatusRow(text: "没有匹配的壁纸", action: "清空筛选") { browser.show(.library) }
            } else {
                EmptyCatalog(label: "壁纸")
            }
        }
    }
}

/// 使用品牌风景作为空态背景，不将其加入真实图库或提供下载。
private struct EmptyCatalog: View {
    let label: String
    @Environment(MobileGallery.self) private var gallery
    /// 复用站点已有风景，按文件地址读取独立 JPEG，避免依赖资源目录的命名规则。
    private static let landscape = Bundle.main.url(forResource: "hills", withExtension: "jpg")
        .flatMap { UIImage(contentsOfFile: $0.path) }
    private var other: YunYuCatalogService {
        gallery.service === gallery.desktop ? gallery.native : gallery.desktop
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer(minLength: 100)
            Text("暂无\(gallery.service.target.label)\(label)")
                .font(.title2.bold()).foregroundStyle(.white)
            Button {
                gallery.choose(other)
            } label: {
                Label("浏览\(other.target.label)壁纸", systemImage: other.target.icon)
                    .font(.headline)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(.white)
            .foregroundStyle(.black)
            .accessibilityIdentifier("gallery.alternative")
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .containerRelativeFrame(.vertical, alignment: .bottom) { length, _ in
            min(620, max(270, length * 0.82))
        }
        .background {
            Color.indigo
                .overlay(alignment: .leading) {
                    if let landscape = Self.landscape {
                        Image(uiImage: landscape).resizable().scaledToFill()
                    }
                }
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom))
        }
        .clipShape(.rect(cornerRadius: 24))
    }
}

/// 推荐首页优先取精选，缺少精选时用最新作品首张作为主图。
private struct HomeFeed: View {
    let page: YunYuHome
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        let latest = page.latest.items
        let featured = page.featured.isEmpty ? Array(latest.prefix(1)) : page.featured
        let remaining = page.featured.isEmpty ? Array(latest.dropFirst()) : latest
        if featured.isEmpty && latest.isEmpty {
            EmptyCatalog(label: "壁纸")
        } else {
            if !featured.isEmpty {
                FeaturedStrip(works: featured, queue: page.featured.isEmpty ? latest : featured)
            }
            if !page.categories.items.isEmpty {
                CategoryStrip(groups: page.categories.items, selected: nil, includeAll: false) { id in
                    gallery.browse(category: id)
                }
            }
            if !remaining.isEmpty || page.latest.nextCursor != nil {
                Button {
                    gallery.browse(category: nil)
                } label: {
                    HStack {
                        Text("最新上架").font(.title3.bold())
                        Spacer()
                        Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
                WorkGrid(works: remaining, service: gallery.service)
            }
        }
    }
}

/// 关键词沿用共享状态层的防抖，分类和排序与当前游标始终一致。
private struct FilterBar: View {
    @Environment(MobileGallery.self) private var gallery
    @FocusState private var typing: Bool
    private var browser: YunYuCatalogStore { gallery.browser }

    var body: some View {
        HStack {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索壁纸", text: Binding(get: { browser.filter.keyword }, set: { browser.search($0) }))
                    .focused($typing)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("gallery.search")
                if !browser.filter.keyword.isEmpty {
                    Button("清空", systemImage: "xmark.circle.fill") { browser.search("") }
                        .labelStyle(.iconOnly).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(.quaternary, in: .rect(cornerRadius: 14))
            Menu {
                Picker("排序", selection: Binding(get: { browser.filter.order }, set: browser.sort)) {
                    Text("最新优先").tag(YunYuOrder.latest)
                    Text("最早优先").tag(YunYuOrder.oldest)
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
            }.accessibilityLabel("排序")
        }
        if !browser.categories.isEmpty {
            CategoryStrip(groups: browser.categories, selected: browser.filter.category, includeAll: true) { id in
                typing = false
                browser.selectCategory(id)
            }
        }
    }
}

/// 横向分类栏允许追加后续分类，不影响作品列表的分页。
private struct CategoryStrip: View {
    let groups: [YunYuGroup]
    let selected: String?
    let includeAll: Bool
    let select: (String?) -> Void
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                if includeAll { chip("全部", id: nil) }
                ForEach(groups) { group in chip(group.name, id: group.id) }
                if includeAll && gallery.browser.categoryCursor != nil {
                    Button("更多分类", action: gallery.browser.moreCategories)
                        .disabled(gallery.browser.loading)
                }
            }
        }.scrollIndicators(.hidden)
    }

    /// 同一分类控件也用于首页快捷入口，首页不显示选中标记。
    private func chip(_ name: String, id: String?) -> some View {
        let active = includeAll && selected == id
        return Button(name) { select(id) }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16).frame(minHeight: 40)
            .background(active ? Color.indigo : Color(.secondarySystemGroupedBackground), in: .capsule)
            .foregroundStyle(active ? Color.white : .primary)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// 失败与无匹配结果均提供就近恢复操作。
struct StatusRow: View {
    let text: String
    let action: String
    let retry: () -> Void
    var body: some View {
        VStack(spacing: 14) {
            Text(text).foregroundStyle(.secondary)
            Button(action, action: retry).buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}
