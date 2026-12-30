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
    let items: [MediaItem]
    let busy: Bool
    let onImport: () -> Void
    let onBrowse: (ContentView.SidebarSection, MediaType?) -> Void
    let onApply: (MediaItem) -> Void
    let onPreview: (GalleryPreview) -> Void
    var previewOpen = false
    // 悬浮导航下方仍绘制完整壁纸，仅将可交互区域移到导航右侧。
    var navigationInset: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = proxy.size.width < 600 ? 16 : 26
            let width = max(1, proxy.size.width - inset * 2 - navigationInset)
            let height = min(760, max(260, min(proxy.size.height * 0.69, proxy.size.width * 0.59)))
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
                        let pixels = MediaThumbnailRequest.featuredSize(width: proxy.size.width, height: height, scale: displayScale)
                        feature(at: index, compact: width < 560, pixels: pixels)
                            .frame(height: height)
                            .padding(.horizontal, -inset).padding(.leading, -navigationInset)
                        shelf("更多壁纸", Array(items.prefix(7).filter { $0.id != items[index].id }), width: width, promote: true) { onBrowse(.library, nil) }
                        shelf("我的收藏", items.filter(\.isFavorite), width: width) { onBrowse(.favorites, nil) }
                        shelf("动态壁纸", items.filter { $0.type == .video }, width: width) { onBrowse(.library, .video) }
                    } else {
                        welcome.frame(height: height).padding(.horizontal, -inset).padding(.leading, -navigationInset)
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
                .padding(.horizontal, inset).padding(.leading, navigationInset).padding(.bottom, 32)
            }
            // 缩略图高度由列宽决定。禁止滚动条占位，避免临界高度下滚动区反复变宽、变窄。
            .scrollIndicators(.never, axes: .vertical)
        }
        .preference(key: DiscoveryColor.self, value: !search.isEmpty || items.isEmpty ? nil : composition)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("发现")
        .searchable(text: $search, prompt: "搜索本地壁纸")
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

    /// 大图延伸至原生侧栏下方。标题避开纹理较密集的位置，鼠标或键盘进入时突出导航。
    private func feature(at index: Int, compact: Bool, pixels: Int) -> some View {
        let item = items[index]
        let inset: CGFloat = compact ? 18 : 30
        let leading = composition?.titleOnLeft == true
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
                    .backgroundExtensionEffect(isEnabled: !reduceTransparency)
                    .overlay {
                        LinearGradient(colors: [.clear, .black.opacity(0.05), .black.opacity(0.60)],
                                       startPoint: .center, endPoint: .bottom)
                    }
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
            VStack(alignment: leading ? .leading : .trailing, spacing: 12) {
                HStack {
                    if items.count > 1 {
                        HStack(spacing: 0) {
                            stepButton(-1, index)
                            stepButton(1, index)
                        }
                        .background(.black.opacity(reduceTransparency ? 0.86 : 0.38), in: .capsule)
                        .opacity(hovered || focused ? 1 : 0.9)
                    }
                    Spacer()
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
                Spacer()
                Text(item.fileURL.deletingPathExtension().lastPathComponent)
                    .font(.custom("Songti SC Bold", fixedSize: compact ? 26 : 36))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .allowsHitTesting(false)
                HStack(spacing: 12) {
                    if item.type == .video {
                        Label("动态壁纸", systemImage: "play.fill").font(.callout).foregroundStyle(.white)
                    }
                    primaryAction("桌面预览", symbol: "display") { show(item, desktop: true) }
                }
            }
            .padding(inset).padding(.leading, navigationInset)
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

    /// 左右导航共用一个有对比度的底板，避免浅色图片上看不清方向。
    private func stepButton(_ offset: Int, _ index: Int) -> some View {
        let name = offset < 0 ? "上一张" : "下一张"
        return Button { step(offset, index) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).contentShape(.rect)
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
                if promote { featuredID = item.id }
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
            .backgroundExtensionEffect(isEnabled: !reduceTransparency)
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
                }.padding(26).padding(.leading, navigationInset)
            }
    }

    /// 来源使用原生图标，避免把重复的示意封面误认为可下载作品。
    private func source(_ section: ContentView.SidebarSection) -> some View {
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

/// 只向窗口传递当前发现页的轻量采色结果，离开页面后自动恢复原生材质。
struct DiscoveryColor: PreferenceKey {
    static let defaultValue: FeaturedComposition? = nil

    /// 同一时刻只有当前主图能提供颜色。
    static func reduce(value: inout FeaturedComposition?, nextValue: () -> FeaturedComposition?) {
        value = nextValue() ?? value
    }
}
