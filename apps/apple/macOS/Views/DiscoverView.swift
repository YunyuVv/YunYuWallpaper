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

/// 发现页展示每日精选，离线或空库时始终保留可实际应用的本地壁纸。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("reduceVideoPower") private var reduceVideoPower = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hovered = false
    @State private var visible = false
    @State private var rotating = false
    @FocusState private var focusedCard: String?
    @State private var composition: FeaturedComposition?
    private var store: YunYuCatalogStore { page.store }
    @State private var day = Date.now
    @State private var preparedCover: URL?
    @State private var sample: MediaItem?
    @State private var artworkFailed = false
    @State private var onlinePreview: OnlinePreview?
    @State private var download: DiscoveryDownload?
    @State private var failure: String?
    @State private var copies: [String: UUID] = [:]
    @Query private var favorites: [YunYuFavorite]
    @Query(WallpaperHistoryView.recent) private var history: [History]
    private var search: String { page.search }
    @State private var position = ScrollPosition(edge: .top)
    @State private var scrolledPastTop = false
    let service: YunYuCatalogService
    let target: YunYuDisplayTarget
    let displays: [DesktopSummary]
    let items: [MediaItem]
    let busy: Bool
    let onImport: () -> Void
    let onBrowse: (MainDestination, MediaType?) -> Void
    let onApply: (MediaItem) -> Void
    let onPreview: (GalleryPreview) -> Void
    var previewOpen = false
    var layout: MainLayout = .standard
    @State var page = BrowserPage()

    /// 打开工作表时一次性固定顺序、预览模式和版本，避免上次预览的模式残留。
    private struct OnlinePreview: Identifiable {
        let selection: YunYuPreview
        let desktop: Bool
        let video: Bool
        var id: String { selection.id }
    }

    /// 两种布局共用通顶主图，搜索结果和减少透明度时保留系统外观。
    private var extendsUnderToolbar: Bool {
        search.isEmpty && !reduceTransparency
    }

    private var content: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 600 ? 16 : 26
            let width = max(1, proxy.size.width - inset * 2)
            // 沉浸模式占满首屏，标准模式留出缩略图。主图之外的分区共享同一滚动位置。
            let height = layout == .immersive ? max(260, proxy.size.height)
                : min(760, max(260, min(proxy.size.height * 0.64, proxy.size.width * 0.59)))
            // 只向上增加主图画幅，工具栏下的翻页、收藏和下方分区保持原位置。
            let topInset = extendsUnderToolbar ? proxy.safeAreaInsets.top : 0
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    if !search.isEmpty {
                        let results = items.filter { $0.matchesGallerySearch(search) }
                        if results.isEmpty {
                            ContentUnavailableView.search(text: search).frame(minHeight: height)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 228), spacing: 14)], spacing: 14) {
                                cards(results, limit: results.count, section: "search")
                            }.padding(.top, 12)
                        }
                    } else {
                        home(width: width, height: height, inset: inset, topInset: topInset)
                    }
                }
                .padding(.horizontal, inset).padding(.bottom, 32)
            }
            // 缩略图高度由列宽决定。禁止滚动条占位，避免临界高度下滚动区反复变宽、变窄。
            .scrollIndicators(.never, axes: .vertical)
            .scrollPosition($position)
            .onAppear { if page.offset > 0 { position.scrollTo(y: page.offset) } }
            .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentOffset.y + $0.contentInsets.top).rounded() }
                action: { _, y in page.offset = y }
            .onChange(of: search) { position.scrollTo(edge: .top) }
            .onChange(of: layout) {
                if search.isEmpty { position.scrollTo(edge: .top) }
            }
            // 仅在滚出页首时切换底色，不逐帧写入滚动偏移或改变布局高度。
            .onScrollGeometryChange(for: Bool.self) { geometry in
                topInset > 0 && geometry.contentOffset.y + geometry.contentInsets.top > 12
            } action: { _, pastTop in
                scrolledPastTop = pastTop
            }
            .overlay(alignment: .top) {
                if topInset > 0 {
                    toolbarBackdrop(height: topInset)
                }
            }
            .ignoresSafeArea(.container, edges: extendsUnderToolbar ? .top : [])
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("发现")
        .toolbarBackgroundVisibility(extendsUnderToolbar && !scrolledPastTop ? .hidden : .automatic, for: .windowToolbar)
        .preference(key: WallpaperBehindToolbar.self, value: extendsUnderToolbar && !scrolledPastTop)
        .wallpaperSearch(text: $page.search, prompt: "搜索本地壁纸")
        .toolbar {
            Button("导入壁纸", systemImage: "plus", action: onImport)
                .keyboardShortcut("o", modifiers: .command).help("导入壁纸")
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .environment(\.browserPage, page)
        .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
        .environment(\.yunYuArtworkRetry, store.revision)
    }

    /// 将定时任务从视图表达式中分离，避免 Release 构建同时推断计时和整段视图的泛型。
    private func refreshOnHour() async {
        guard scenePhase == .active else { return }
        while !Task.isCancelled {
            let now = Date.now
            day = now
            let hourEnd = Calendar.current.dateInterval(of: .hour, for: now)?.end
            let delay: TimeInterval = hourEnd?.timeIntervalSince(now) ?? 3600
            do {
                try await Task.sleep(for: Duration.seconds(max(1.0, delay)))
            } catch {
                return
            }
        }
    }

    /// 素材和日期变化只更新发现页内容，与下载目标及预览弹窗的状态分开处理。
    private var discoveryContent: some View {
        content
        .onAppear {
            if items.isEmpty && sample == nil { sample = DiscoverySample.preview() }
            target.refresh()
        }
        .onChange(of: items.first?.id) { oldID, newID in
            if newID == nil { sample = DiscoverySample.preview() }
            if let oldID, !items.contains(where: { $0.id == oldID }) { return }
            if download == nil && onlinePreview == nil && !copies.values.contains(where: { $0 == newID }) {
                page.featured = newID
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            day = .now
            if download == nil && onlinePreview == nil && !store.loading { store.refresh() }
        }
        .task(id: scenePhase) { await refreshOnHour() }
        .task(id: store.revision) { await store.load(service) }
    }

    var body: some View {
        discoveryContent
        .task(id: download?.id) {
            guard let download else { return }
            await applyOnline(download)
        }
        .onChange(of: target.screenID) { cancelDownload() }
        .onChange(of: target.fitMode) { cancelDownload() }
        .onChange(of: target.selectedIDs) { cancelDownload() }
        .onChange(of: target.pixelSizes) { cancelDownload() }
        .onChange(of: search.isEmpty) { _, empty in if !empty { cancelDownload() } }
        .onDisappear { cancelDownload() }
        .sheet(item: $onlinePreview) { preview in
            YunYuDetailView(selection: preview.selection, service: service, onApply: onApply,
                            target: target, desktop: preview.desktop, preferVideo: preview.video)
        }
        .alert("壁纸操作失败", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("好", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    /// 首屏与下方分区使用相同的当日顺序，不随窗口宽度变化重新选图。
    @ViewBuilder private func home(width: CGFloat, height: CGFloat, inset: CGFloat, topInset: CGFloat) -> some View {
        let works = DiscoverySelection.daily(store.homepage, day: day)
        let local = items.first { $0.id == page.featured }
        let work = download?.work ?? DiscoverySelection.selected(in: works, id: page.onlineID,
            local: local != nil || artworkFailed, offline: store.failure != nil)
        // 首次展示在线精选前先准备小图。慢网时保留本地操作，手动选图则立即响应。
        let firstCover = page.onlineID == nil && download == nil ? work?.thumbnailUrl : nil
        let preparing = firstCover != nil && preparedCover != firstCover
        let compact = width < 560 || height < 355
        let selected = local ?? items.first { $0.id == CurrentWallpaperStore.shared.currentItemID } ?? items.first ?? sample
        Group {
            if let work, !preparing {
                onlineFeature(work, works: works, compact: compact, topInset: topInset)
            } else if let selected {
                let pixels = MediaThumbnailRequest.featuredSize(width: width + inset * 2, height: height + topInset, scale: displayScale)
                feature(selected, compact: compact, pixels: pixels, topInset: topInset)
            } else {
                welcome
            }
        }
        .frame(height: height).padding(.top, topInset).padding(.horizontal, -inset)
        .task(id: rotationID(work: work, count: works.count, preparing: preparing)) {
            guard let work, rotationID(work: work, count: works.count, preparing: preparing) != nil,
                  let index = works.firstIndex(where: { $0.id == work.id }) else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard !Task.isCancelled else { return }
            page.onlineID = works[(index + 1) % works.count].id
        }
        .task(id: firstCover) {
            guard let firstCover, firstCover != preparedCover else { return }
            do {
                _ = try await YunYuArtwork.thumbnail(firstCover, service: service)
                try Task.checkCancellation()
                preparedCover = firstCover
            } catch {
                if !Task.isCancelled { artworkFailed = true }
            }
        }

        if !works.isEmpty && !preparing { dailyShelf(works, selected: work?.id, width: width) }
        if store.failure != nil || artworkFailed {
            HStack {
                Label(artworkFailed ? "精选封面暂不可用" : "暂时无法更新精选", systemImage: "icloud.slash")
                Spacer()
                Button("重试") {
                    artworkFailed = false
                    store.refresh()
                }.disabled(store.loading || download != nil).keyboardShortcut("r", modifiers: .command)
            }.foregroundStyle(.secondary)
        }
        let videos = DesktopFavorites.distinct(items.filter { $0.type == .video })
        if !preparing, let home = store.homepage {
            let online = DiscoverySelection.onlineVideos(home, local: videos, source: service.source)
            let personal = DiscoverySelection.recommendations(home, items: items, favorites: favorites,
                source: service.source, hour: Calendar.current.component(.hour, from: day))
            let dailyIDs = Set(works.map(\.id))
            let picks = personal.filter { !$0.hasVideo && !dailyIDs.contains($0.id) }
            if !picks.isEmpty { onlineShelf(picks, width: width, video: false) }
            if !online.isEmpty { onlineShelf(online, width: width, video: true) }
        }
        shelf("我的壁纸", items, width: width, promote: true) { onBrowse(.library, nil) }
        shelf("本地动态", videos, width: width) { onBrowse(.library, .video) }
        shelf("我的收藏", DesktopFavorites.distinct(items.filter(\.isFavorite)), width: width) { onBrowse(.favorites, nil) }
        shelf("最近使用", DiscoverySelection.recent(history), width: width) { onBrowse(.recent, nil) }
        if items.count < 4 && works.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("在线探索").font(.title2.bold())
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: width < 530 ? 1 : 3), spacing: 16) {
                    source(.yunyu)
                    source(.bing)
                    source(.pexels)
                }
            }
        }
    }

    /// 主图可见且空闲时才安排下一次切换。指针停留、下载、预览或退到后台均取消计时。
    private func rotationID(work: YunYuWork?, count: Int, preparing: Bool) -> String? {
        guard rotating, count > 1, visible, !hovered, !preparing, !busy, !reduceMotion, !lowPower,
              scenePhase == .active, !previewOpen, onlinePreview == nil, download == nil else { return nil }
        return work?.id
    }

    /// 用渐隐遮罩衬托顶部导航，滚动时切换到系统底色，保留标题栏的窗口拖动行为。
    private func toolbarBackdrop(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.24), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: height * 1.8)
                .opacity(scrolledPastTop ? 0 : 1)
            Color(nsColor: .windowBackgroundColor)
                .frame(height: height)
                .opacity(scrolledPastTop ? 1 : 0)
        }
        .allowsHitTesting(false)
        // 壁纸可以画到窗口顶边，标题栏空白处仍用于激活和拖动窗口，不能触发下层的主图预览。
        .overlay(alignment: .top) {
            Color.clear.frame(height: height)
                .contentShape(.rect)
                .gesture(WindowDragGesture())
        }
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: scrolledPastTop)
    }

    /// 本地和内置壁纸都可直接设置，视频只有可见、悬停且节能选项允许时才播放。
    private func feature(_ item: MediaItem, compact: Bool, pixels: Int, topInset: CGFloat) -> some View {
        let preview = item.type == .video && visible && hovered && scenePhase == .active
            && !reduceMotion && !reduceVideoPower && !lowPower && !previewOpen && onlinePreview == nil
        let step: ((Int) -> Void)? = items.count > 1 ? { offset in
            guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
            rotating = false
            page.featured = items[(index + offset + items.count) % items.count].id
        } : nil
        return DiscoveryHero(title: item.discoveryTitle, summary: Self.summary(for: item),
                             target: target, displays: displays,
                             leading: layout == .immersive || composition?.titleOnLeft != false,
                             compact: compact, topInset: topInset, active: current == item.id, busy: busy,
                             videoDownload: false, download: nil, cancel: cancelDownload,
                             preview: { show(item, desktop: $0) }, apply: { onApply(item) }, step: step) {
            MediaThumbnailView(item: item, maximumPixelSize: pixels, onComposition: { composition = $0 })
                .id(item.id)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: item.id)
                .overlay {
                    if preview { WallpaperHoverVideo(item: item).id(item.id) }
                }
        } favorite: { favoriteButton(item) }
        .onHover { hovered = $0 }
        .onScrollVisibilityChange(threshold: 0.55) { visible = $0 }
    }

    /// 避免将正在另一块屏幕使用的素材误标为当前目标。
    private var current: UUID? {
        DiscoverySelection.current(displays, target: target.screenID)
    }

    /// 在线作品优先取高清海报，原图和视频只在用户明确点击设置后下载。
    private func onlineFeature(_ work: YunYuWork, works: [YunYuWork], compact: Bool, topInset: CGFloat) -> some View {
        let step: ((Int) -> Void)? = works.count > 1 ? { offset in
            guard let index = works.firstIndex(where: { $0.id == work.id }) else { return }
            rotating = false
            page.onlineID = works[(index + offset + works.count) % works.count].id
        } : nil
        let active = current != nil && (current == copies[work.id] || items.contains {
            $0.id == current && $0.catalogKey == service.source + "|" + work.id && ($0.type == .image) == work.hasImage
        })
        let type = work.hasImage ? "图片壁纸" : "动态壁纸"
        return DiscoveryHero(title: work.title, summary: type + "  ·  " + work.categoryName,
                             target: target, displays: displays, leading: layout == .immersive, compact: compact,
                             topInset: topInset, active: active, busy: busy, videoDownload: !work.hasImage,
                             download: download, cancel: cancelDownload, preview: { desktop in
            onlinePreview = OnlinePreview(selection: YunYuPreview(work, in: works), desktop: desktop, video: false)
        }, apply: {
            guard download == nil, !busy, target.screen != nil else { return }
            page.onlineID = work.id
            download = DiscoveryDownload(work: work, target: target)
        }, step: step) {
            YunYuArtwork(url: work.thumbnailUrl, service: service, poster: work, radius: 0,
                         onUnavailable: { if download == nil { artworkFailed = true } })
                .id(work.id)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: work.id)
                .overlay {
                    if work.hasVideo && hovered && visible && !previewOpen && onlinePreview == nil && download == nil {
                        WallpaperHoverVideo(work: work, service: service).id(work.id)
                    }
                }
        } favorite: {
            YunYuFavoriteButton(work: work, service: service, onImage: true, hovered: true)
        }
        .onHover { hovered = $0 }
        .onScrollVisibilityChange(threshold: 0.55) { visible = $0 }
    }

    /// 推荐和视频分区共用一行卡片，明确区分默认打开的媒体版本。
    private func onlineShelf(_ works: [YunYuWork], width: CGFloat, video: Bool) -> some View {
        let columns = min(6, max(1, Int((width + 14) / 213)))
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(video ? "最新动态" : "为你推荐").font(.title2.bold())
                Spacer()
                Button { onBrowse(.yunyu, video ? .video : nil) } label: {
                    HStack(spacing: 5) {
                        Text("查看全部")
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: columns)) {
                ForEach(works.prefix(columns)) { work in
                    YunYuWorkTile(work: work, service: service) { selected in
                        onlinePreview = OnlinePreview(selection: YunYuPreview(selected, in: works), desktop: false, video: video)
                    }
                }
            }
            .environment(\.preferDynamic, video).disabled(download != nil)
            .onKeyPress(.leftArrow) { moveOnline(Array(works.prefix(columns)), step: -1) }
            .onKeyPress(.rightArrow) { moveOnline(Array(works.prefix(columns)), step: 1) }
        }
    }

    /// 推荐分区的方向键只在本行已显示的作品之间移动。
    private func moveOnline(_ works: [YunYuWork], step: Int) -> KeyPress.Result {
        if let next = page.neighbor(works.map { "work:" + $0.id }, step: step) { page.move(to: next) }
        return .handled
    }

    /// 只取消当前在线任务，已成功设置的桌面交由系统撤销入口管理。
    private func cancelDownload() {
        download?.transfer.cancel()
        download = nil
    }

    /// 仅当前请求可回写界面。传输失败保留浏览位置，允许用户重新点击。
    private func applyOnline(_ request: DiscoveryDownload) async {
        defer { if download === request { download = nil } }
        do {
            try await request.run(service: service, context: context, target: target) { item in
                guard download === request, !busy else { return }
                copies[request.work.id] = item.id
                onApply(item)
            }
            if download === request { failure = request.transfer.failure }
        } catch {
            guard !Task.isCancelled, download === request else { return }
            failure = YunYuError.message(for: error)
            LogCenter.log("[发现] 精选壁纸校验失败", level: .warning)
        }
    }

    /// 精选缩略图与主图同步。窄窗横向滚动，选中描边不改变卡片宽度。
    private func dailyShelf(_ works: [YunYuWork], selected: String?, width: CGFloat) -> some View {
        let columns = max(2, min(6, Int((width + 14) / 204)))
        let cell = (width + 14) / CGFloat(columns) - 14
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("今日精选").font(.title2.bold())
                if works.count > 1 && !reduceMotion && !lowPower {
                    let label = rotating ? "暂停轮播" : "轮播精选"
                    Button(label, systemImage: rotating ? "pause.circle" : "play.circle") {
                        rotating.toggle()
                        if rotating {
                            page.featured = nil
                            page.onlineID = selected ?? works.first?.id
                            position.scrollTo(edge: .top)
                        }
                    }
                    .buttonStyle(.plain).labelStyle(.iconOnly).help(label).foregroundStyle(.secondary)
                    .disabled(download != nil)
                }
                Spacer()
                Button { onBrowse(.yunyu, nil) } label: {
                    HStack(spacing: 5) {
                        Text("浏览图库")
                        Image(systemName: "chevron.right").font(.caption)
                    }
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(works) { work in
                            let chosen = work.id == selected
                            Button {
                                rotating = false
                                page.featured = nil
                                page.onlineID = work.id
                                artworkFailed = false
                                position.scrollTo(edge: .top)
                            } label: {
                                YunYuArtwork(url: work.thumbnailUrl, service: service, radius: 10)
                                    .frame(width: cell)
                                    .overlay(alignment: .bottomLeading) {
                                        if work.hasVideo {
                                            Image(systemName: "play.fill").font(.caption2)
                                                .frame(width: 23, height: 23).foregroundStyle(.white)
                                                .background(.black.opacity(0.42), in: .circle).padding(8)
                                        }
                                    }
                                    .overlay {
                                        if chosen {
                                            RoundedRectangle(cornerRadius: 13)
                                                .stroke(Color.accentColor, lineWidth: 2).padding(-3)
                                        }
                                    }
                            }
                            .buttonStyle(.plain).disabled(download != nil).id(work.id)
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                onlinePreview = OnlinePreview(selection: YunYuPreview(work, in: works), desktop: false, video: false)
                            })
                            .onKeyPress(.space) {
                                onlinePreview = OnlinePreview(selection: YunYuPreview(work, in: works), desktop: false, video: false)
                                return .handled
                            }
                            .accessibilityLabel(work.title + "，" + work.mediaLabel)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }.padding(.vertical, 5).padding(.horizontal, 5)
                }
                .scrollIndicators(.hidden).padding(.horizontal, -5)
                .onChange(of: selected) { if let selected { reader.scrollTo(selected) } }
            }
        }
    }

    /// 只读取库内已有元数据，缺失时省略，切图不触发文件读取或视频解码。
    static func summary(for item: MediaItem) -> String {
        var parts = [item.type == .video ? "动态壁纸" : "静态壁纸"]
        if let width = item.width, let height = item.height, width > 0, height > 0, width.isFinite, height.isFinite {
            parts.append(String(format: "%.0f × %.0f", width, height))
        }
        if item.type == .video {
            if let duration = item.duration, duration > 0, duration < Double(Int.max) {
                let seconds = Int(duration.rounded())
                parts.append(String(format: "%ld:%02ld", seconds / 60, seconds % 60))
            }
            if let rate = item.frameRate, rate.isFinite, rate > 0 {
                parts.append(String(format: "%.0f FPS", rate))
            }
        }
        if let size = item.sizeBytes, size > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: "  ·  ")
    }

    /// 收藏与预览在同一位置可用，切换状态时不改变操作区宽度。
    private func favoriteButton(_ item: MediaItem) -> some View {
        Button {
            do { try DiscoverySample.toggleFavorite(item, in: context) }
            catch { failure = "无法保存收藏" }
        } label: {
            Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(item.isFavorite ? Color.pink : .white)
                .frame(width: 34, height: 34).contentShape(.circle)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .background(.black.opacity(reduceTransparency ? 0.86 : 0.38), in: .circle)
        .help(item.isFavorite ? "取消收藏" : "收藏")
    }

    /// 内置图预览不预先写入库。已有素材仍沿用本地浏览顺序。
    private func show(_ item: MediaItem, desktop: Bool) {
        if let preview = GalleryPreview(item: item, in: items.isEmpty ? [item] : items, desktop: desktop) {
            onPreview(preview)
        }
    }

    /// 对比度固定的主按钮在任意壁纸、窗口失焦和降低透明度时都保留清晰轮廓。
    private func primaryAction(_ name: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: symbol).font(.headline).foregroundStyle(.black)
                .padding(.horizontal, 16).frame(height: 34)
                .background(.white.opacity(reduceTransparency ? 1 : 0.94), in: .capsule)
        }.buttonStyle(.plain)
    }

    // shelf：只生成首行封面，进入预览后可以连续浏览完整分区。
    @ViewBuilder
    private func shelf(_ title: String, _ collection: [MediaItem], width: CGFloat, promote: Bool = false, open: @escaping () -> Void) -> some View {
        if !collection.isEmpty {
            let count = min(6, max(1, Int((width + 14) / 213)))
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
                    cards(collection, limit: count, section: title, promote: promote)
                }
            }
        }
    }

    // cards：分区展示指定数量，搜索页延迟渲染完整结果集。
    private func cards(_ collection: [MediaItem], limit: Int, section: String, promote: Bool = false) -> some View {
        ForEach(collection.prefix(limit), id: \.id) { item in
            let id = section + item.id.uuidString
            let open = {
                if let preview = GalleryPreview(item: item, in: collection) { onPreview(preview) }
            }
            Button {
                focusedCard = id
                page.highlighted = id
                if promote {
                    cancelDownload()
                    rotating = false
                    page.featured = item.id
                }
            } label: {
                MediaCard(item: item, isSelected: page.highlighted == id || (promote && page.featured == item.id),
                          isActive: current == item.id, isGalleryStyle: true, isKeyboardFocused: focusedCard == id)
            }
            .buttonStyle(.plain).disabled(download != nil).accessibilityLabel(item.discoveryTitle)
            .focusable().focused($focusedCard, equals: id).focusEffectDisabled()
            .simultaneousGesture(TapGesture(count: 2).onEnded { open() })
            .onKeyPress(.space) { open(); return .handled }
            .onKeyPress(.return) { open(); return .handled }
            .onKeyPress(.leftArrow) { moveLocal(collection, limit: limit, section: section, step: -1) }
            .onKeyPress(.rightArrow) { moveLocal(collection, limit: limit, section: section, step: 1) }
            .contextMenu {
                Button("大图预览", action: open)
                Button("设为壁纸") { onApply(item) }
                Button(item.isFavorite ? "取消收藏" : "收藏") {
                    do { try DiscoverySample.toggleFavorite(item, in: context) }
                    catch { failure = "无法保存收藏" }
                }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
            }
            .id(id)
        }
    }

    /// 分区名参与焦点定位，同一素材同时出现在最近和收藏时不会跳至另一行。
    private func moveLocal(_ items: [MediaItem], limit: Int, section: String, step: Int) -> KeyPress.Result {
        let ids = items.prefix(limit).map { section + $0.id.uuidString }
        guard let next = page.neighbor(ids, step: step) else { return .handled }
        page.highlighted = next
        position.scrollTo(id: next)
        focusedCard = next
        return .handled
    }

    /// 空库保留离线风景，并列提供导入和正式图库入口，不自动下载素材。
    private var welcome: some View {
        let hour = Calendar.current.component(.hour, from: Date.now)
        return DiscoveryLandscape(palette: (6..<12).contains(hour) ? .ocean : (12..<17).contains(hour) ? .desert : .sunset)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("云屿壁纸").font(.custom("Songti SC Bold", fixedSize: 36)).foregroundStyle(.white)
                    HStack(spacing: 12) {
                        primaryAction("浏览图库", symbol: "cloud.sun") { onBrowse(.yunyu, nil) }
                        Button(action: onImport) {
                            Label("导入壁纸", systemImage: "plus").font(.headline).foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(.white.opacity(0.18), in: .capsule)
                        }.buttonStyle(.plain)
                    }
                }.padding(26)
            }
    }

    /// 来源使用原生图标，避免把重复的示意封面误认为可下载作品。
    private func source(_ section: MainDestination) -> some View {
        Button { onBrowse(section, nil) } label: {
            HStack(spacing: 10) {
                Image(systemName: section.systemImage).font(.title2).foregroundStyle(.tint)
                Text(section.rawValue).font(.headline)
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}
