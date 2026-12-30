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

// DiscoverView：首页只从本地取景，不轮播、不自动请求在线来源。
struct DiscoverView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var featuredID: UUID?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("reduceVideoPower") private var reduceVideoPower = true
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var hovered = false
    @State private var visible = false
    @State private var playingID: UUID?
    @State private var composition: FeaturedComposition?
    @FocusState private var focused: Bool
    @State private var search = ""
    @State private var position = ScrollPosition(edge: .top)
    @State private var scrolledPastTop = false
    let items: [MediaItem]
    let busy: Bool
    let onImport: () -> Void
    let onBrowse: (MainDestination, MediaType?) -> Void
    let onApply: (MediaItem) -> Void
    let onPreview: (GalleryPreview) -> Void
    var previewOpen = false
    var layout: MainLayout = .standard

    /// 两种布局共用通顶主图，搜索结果和减少透明度时保留系统外观。
    private var extendsUnderToolbar: Bool {
        search.isEmpty && !reduceTransparency
    }

    var body: some View {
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
                                cards(results, limit: results.count)
                            }.padding(.top, 12)
                        }
                    } else if !items.isEmpty {
                        let id = featuredID ?? CurrentWallpaperStore.shared.currentItemID
                        let index = items.firstIndex { $0.id == id } ?? 0
                        let pixels = MediaThumbnailRequest.featuredSize(width: proxy.size.width, height: height + topInset, scale: displayScale)
                        feature(at: index, compact: width < 560 || height < 355, pixels: pixels, topInset: topInset)
                            .frame(height: height).padding(.top, topInset)
                            .padding(.horizontal, -inset)
                        shelf("更多壁纸", Array(items.prefix(7).filter { $0.id != items[index].id }), width: width, promote: true) { onBrowse(.library, nil) }
                        shelf("我的收藏", items.filter(\.isFavorite), width: width) { onBrowse(.favorites, nil) }
                        shelf("动态壁纸", items.filter { $0.type == .video }, width: width) { onBrowse(.library, .video) }
                    } else {
                        welcome.frame(height: height + topInset).padding(.horizontal, -inset)
                    }
                    if search.isEmpty && items.count < 4 {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("在线探索").font(.title2.bold())
                            let columns = width < 530 ? 1 : 3
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: columns), spacing: 16) {
                                source(.yunyu)
                                source(.bing)
                                source(.pexels)
                            }
                        }
                    }
                }
                .padding(.horizontal, inset).padding(.bottom, 32)
            }
            // 缩略图高度由列宽决定。禁止滚动条占位，避免临界高度下滚动区反复变宽、变窄。
            .scrollIndicators(.never, axes: .vertical)
            .scrollPosition($position)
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
        .wallpaperSearch(text: $search, prompt: "搜索本地壁纸")
        .toolbar {
            Button("导入壁纸", systemImage: "plus", action: onImport)
                .keyboardShortcut("o", modifiers: .command).help("导入壁纸")
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onChange(of: CurrentWallpaperStore.shared.currentItemID) { featuredID = $1 }
        .onChange(of: items.first?.id) { _, newID in featuredID = newID }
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

    /// 首屏只展示当前素材。按钮命中区留在标题栏下方，视频继续按悬停和节能条件播放。
    private func feature(at index: Int, compact: Bool, pixels: Int, topInset: CGFloat) -> some View {
        let item = items[index]
        let inset: CGFloat = compact ? 18 : 30
        let leading = layout == .immersive || composition?.titleOnLeft != false
        let preview = item.type == .video && visible && hovered && scenePhase == .active
            && !reduceMotion && !reduceVideoPower && !lowPower && !previewOpen
        return ZStack {
            Button { show(item) } label: {
                MediaThumbnailView(item: item, maximumPixelSize: pixels, onComposition: { composition = $0 })
                    .id(item.id)
                    .overlay {
                        if preview, playingID == item.id {
                            VideoPlayerView(item: item, isMuted: true, insideScrollView: false)
                                .id(item.id).allowsHitTesting(false)
                        }
                    }
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.35),
                            .init(color: .black.opacity(0.16), location: 0.60),
                            .init(color: .black.opacity(0.70), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    // 仅向上延长图像，预览按钮的命中范围和悬停视频区域都从工具栏下方开始。
                    .padding(.top, -topInset)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focused($focused)
            .accessibilityLabel("预览\(item.fileURL.lastPathComponent)")
            .onKeyPress(.space) { show(item); return .handled }
            .onKeyPress(.leftArrow) { step(-1, index); return .handled }
            .onKeyPress(.rightArrow) { step(1, index); return .handled }
            .contextMenu {
                Button("桌面预览", systemImage: "menubar.dock.rectangle") { show(item, desktop: true) }
                Button("设为壁纸", systemImage: "display") { onApply(item) }.disabled(busy)
            }
            if items.count > 1 {
                HStack {
                    stepButton(-1, index)
                    Spacer()
                    stepButton(1, index)
                }
                .padding(.horizontal, compact ? 12 : 20)
                .offset(y: compact ? -46 : -20)
                .opacity(hovered || focused ? 1 : 0.84)
            }
            VStack(alignment: leading ? .leading : .trailing, spacing: 10) {
                Text(item.fileURL.deletingPathExtension().lastPathComponent)
                    .font(.custom("Songti SC Bold", fixedSize: compact ? 27 : 38))
                    .lineLimit(1).truncationMode(.middle)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .allowsHitTesting(false)
                Text(Self.summary(for: item))
                    .font(.callout.weight(.medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.86))
                    .lineLimit(1).allowsHitTesting(false)
                HStack(spacing: 10) {
                    primaryAction("桌面预览", symbol: "display") { show(item, desktop: true) }
                    favoriteButton(item)
                }
                .padding(.top, 5)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .bottomLeading : .bottomTrailing)
            .padding(inset)
            if items.count > 1 {
                pageIndicator(index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .bottomTrailing : .bottomLeading)
                    .padding(inset)
            }
        }
        .onHover { hovered = $0 }
        .onScrollVisibilityChange(threshold: 0.55) { visible = $0 }
        // 仅为停留的主图播放一次短预览，离屏、切图和节能状态变化都会撤销任务。
        .task(id: preview ? item.id : nil) {
            playingID = nil
            guard preview else { return }
            do {
                try await Task.sleep(for: .milliseconds(650))
                playingID = item.id
                try await Task.sleep(for: .seconds(5))
                playingID = nil
            } catch { return }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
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
            item.isFavorite.toggle()
            try? context.save()
        } label: {
            Label(item.isFavorite ? "取消收藏" : "收藏", systemImage: item.isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(item.isFavorite ? Color.pink : .white)
                .frame(width: 34, height: 34).contentShape(.circle)
        }
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .background(.black.opacity(reduceTransparency ? 0.86 : 0.38), in: .circle)
        .help(item.isFavorite ? "取消收藏" : "收藏")
    }

    /// 只展示邻近的七个位置，素材数量增加时也不会为每张壁纸创建一个按钮。
    private func pageIndicator(_ index: Int) -> some View {
        let start = min(max(0, index - 3), max(0, items.count - 7))
        return HStack(spacing: 0) {
            ForEach(items[start...].prefix(7), id: \.id) { item in
                let selected = item.id == items[index].id
                Button { featuredID = item.id } label: {
                    Capsule().fill(.white.opacity(selected ? 1 : 0.5))
                        .frame(width: selected ? 15 : 6, height: 6)
                        .frame(width: 20, height: 34).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到\(item.fileURL.deletingPathExtension().lastPathComponent)")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: index)
    }

    /// 预览保留完整浏览顺序，切换主图和进入模拟桌面均不触发壁纸写入。
    private func show(_ item: MediaItem, desktop: Bool = false) {
        if let preview = GalleryPreview(item: item, in: items, desktop: desktop) { onPreview(preview) }
    }

    /// 键盘和按钮使用同一套循环顺序。
    private func step(_ offset: Int, _ index: Int) {
        guard !items.isEmpty else { return }
        featuredID = items[(index + offset + items.count) % items.count].id
    }

    /// 对比度固定的主按钮在任意壁纸、窗口失焦和降低透明度时都保留清晰轮廓。
    private func primaryAction(_ name: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: symbol).font(.headline).foregroundStyle(.black)
                .padding(.horizontal, 16).frame(height: 34)
                .background(.white.opacity(reduceTransparency ? 1 : 0.94), in: .capsule)
        }.buttonStyle(.plain)
    }

    /// 两侧翻页按钮各自带有底色，避免浅色图片上看不清方向。
    private func stepButton(_ offset: Int, _ index: Int) -> some View {
        let name = offset < 0 ? "上一张" : "下一张"
        return Button { step(offset, index) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36).contentShape(.circle)
                .background(.black.opacity(reduceTransparency ? 0.86 : 0.32), in: .circle)
        }.buttonStyle(.plain).accessibilityLabel(name).help(name)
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
                    cards(collection, limit: count, promote: promote)
                }
            }
        }
    }

    // cards：分区展示指定数量，搜索页延迟渲染完整结果集。
    private func cards(_ collection: [MediaItem], limit: Int, promote: Bool = false) -> some View {
        ForEach(collection.prefix(limit), id: \.id) { item in
            Button {
                if promote {
                    featuredID = item.id
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { position.scrollTo(edge: .top) }
                }
                else if let preview = GalleryPreview(item: item, in: collection) { onPreview(preview) }
            } label: {
                MediaCard(item: item, isSelected: false, isGalleryStyle: true)
            }
            .buttonStyle(.plain).accessibilityLabel(item.fileURL.lastPathComponent)
        }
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
