import SwiftData
import SwiftUI

/// 详情内的收藏状态独立订阅同一数据库，列表与全屏视图同步更新。
struct WorkViewer: View {
    let selection: GallerySelection
    @Query private var favorites: [YunYuFavorite]
    @State private var immersive = false
    @State private var fill = false
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        @Bindable var gallery = gallery
        WorkPage(selection: selection, immersive: $immersive, fill: $fill)
            .id(selection.preview.current.id)
            .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
            .preferredColorScheme(.dark)
            .statusBarHidden(immersive)
            .alert("无法更新收藏", isPresented: $gallery.favoriteError) {
                Button("好", role: .cancel) {}
            }
    }
}

/// 逐张核验可见性和下载规格，切图时随子视图一起取消旧请求。
private struct WorkPage: View {
    let selection: GallerySelection
    @Binding var immersive: Bool
    @Binding var fill: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var vertical
    @State private var poster: CGImage?
    @State private var detail: YunYuDetail?
    @State private var versionID: String?
    @State private var error: String?
    @State private var retry = 0
    @State private var transfer = WallpaperDownload()
    private var work: YunYuWork { selection.preview.current }
    private var service: YunYuCatalogService { selection.service }
    private var versions: [YunYuAsset] { detail?.versions.filter { $0.fileExtension != nil } ?? [] }
    private var selected: YunYuAsset? { versions.first { $0.id == versionID } ?? versions.first }

    var body: some View {
        @Bindable var transfer = transfer
        ZStack {
            Color.black.ignoresSafeArea()
            if let poster {
                Color.clear.overlay {
                    Image(decorative: poster, scale: 1).resizable().scaledToFill()
                }.clipped().blur(radius: 60).opacity(0.42).ignoresSafeArea()
            }
            Rectangle().fill(.clear)
                .overlay {
                    if let poster {
                        Image(decorative: poster, scale: 1)
                            .resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                    } else if error == nil {
                        ProgressView().tint(.white)
                    }
                }
                .clipped().contentShape(.rect)
                .ignoresSafeArea()
                // 先判定滑动，避免一次翻页同时触发点击而隐藏工具栏。
                .gesture(swipe.exclusively(before: TapGesture().onEnded { toggleControls() }))
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(immersive ? "显示操作" : "全屏预览")
                .accessibilityIdentifier("viewer.image")
                .accessibilityAction { toggleControls() }
                .disabled(transfer.busy)
            if !immersive || transfer.busy {
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 4)
                    controls
                }
            }
        }
        .foregroundStyle(.white)
        .task(id: retry) { await load() }
        .onDisappear { transfer.cancel() }
        .sheet(item: $transfer.exported) { file in FileActivity(file: file) }
        .alert("未能保存", isPresented: Binding(get: { transfer.failure != nil }, set: { if !$0 { transfer.failure = nil } })) {
            if transfer.denied {
                Button("打开设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
            Button("好", role: .cancel) {}
        } message: { Text(transfer.failure ?? "") }
    }

    /// 工具栏在下载时禁用关闭和翻页，保留可取消的传输状态。
    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.bold()).frame(width: 44, height: 44)
            }.accessibilityLabel("关闭预览")
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { fill.toggle() }
            } label: {
                Image(systemName: fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(fill ? "查看完整图片" : "铺满屏幕预览")
            .accessibilityIdentifier("viewer.fit")
            Spacer()
            if selection.preview.works.count > 1 {
                Button { move(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("上一张")
                Text("\(selection.preview.index + 1) / \(selection.preview.works.count)")
                    .monospacedDigit().font(.subheadline)
                Button { move(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.accessibilityLabel("下一张")
            }
            Spacer()
            HeartButton(work: work, service: service, inViewer: true)
        }
        .disabled(transfer.busy)
        .padding(.horizontal, 14).padding(.bottom, 20)
        .background(LinearGradient(colors: [.black.opacity(0.74), .clear], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea(edges: .top))
    }

    /// 纵向与横向使用相同操作，窄高度下减少次要信息。
    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if vertical != .compact {
                Text(work.title).font(.title2.bold()).lineLimit(2)
                Text([work.categoryName, service.target.label + "壁纸", detail?.attribution]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
            if let error {
                HStack {
                    Text(error).font(.callout)
                    Spacer()
                    Button("重试") { retry += 1 }.buttonStyle(.bordered)
                }
            }
            if transfer.busy {
                HStack {
                    ProgressView(value: Double(transfer.progress), total: 100).tint(.white)
                    Text(transfer.saving ? "保存中" : "\(transfer.progress)%").monospacedDigit()
                    if !transfer.saving { Button("取消", action: transfer.cancel) }
                }.frame(minHeight: 48)
            } else if let selected {
                HStack(spacing: 10) {
                    versionMenu(selected)
                    Spacer(minLength: 0)
                    Button {
                        transfer.start(.share, asset: selected, work: work, service: service)
                    } label: {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                            .background(.white.opacity(0.18), in: .circle)
                    }.accessibilityLabel("下载并分享或存储到文件").accessibilityIdentifier("viewer.export")
                    let saved = transfer.savedIDs.contains(selected.sha256)
                    Button {
                        transfer.start(.photos, asset: selected, work: work, service: service)
                    } label: {
                        Label(saved ? "已保存" : "保存到相册", systemImage: saved ? "checkmark" : "arrow.down.to.line")
                            .font(.subheadline.bold()).foregroundStyle(.black)
                            .padding(.horizontal, 14).frame(minHeight: 46)
                            .background(.white, in: .capsule)
                    }
                    .disabled(saved).accessibilityIdentifier("viewer.save")
                }
            } else if detail != nil {
                Text("暂无受支持的下载格式")
            } else if error == nil {
                ProgressView().tint(.white).frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .padding(.horizontal, 20).padding(.bottom, 18).padding(.top, 34)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.8), .black.opacity(0.94)],
                                   startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .bottom))
    }

    /// 只列出正式成品，内容摘要与大小来自刚核验的详情。
    private func versionMenu(_ asset: YunYuAsset) -> some View {
        Menu {
            ForEach(versions) { version in
                Button {
                    versionID = version.id
                } label: {
                    let size = ByteCountFormatter.string(fromByteCount: version.sizeBytes, countStyle: .file)
                    Label(String("\(version.width) × \(version.height) · \(version.fileExtension?.uppercased() ?? "") · \(size)"),
                          systemImage: version.id == asset.id ? "checkmark" : (version.isVideo ? "video" : "photo"))
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(verbatim: "\(asset.width) × \(asset.height)")
                    if versions.count > 1 { Image(systemName: "chevron.down").font(.caption) }
                }.font(.subheadline.bold())
                let size = ByteCountFormatter.string(fromByteCount: asset.sizeBytes, countStyle: .file)
                Text("\(asset.fileExtension?.uppercased() ?? "") · \(size)").font(.caption)
            }
            .lineLimit(1).minimumScaleFactor(0.75).frame(minHeight: 44)
        }
        .disabled(versions.count < 2)
        .accessibilityLabel("选择下载规格")
    }

    /// 轻点和辅助功能激活共用操作，传输时保持进度条可见。
    private func toggleControls() {
        guard !transfer.busy else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { immersive.toggle() }
    }

    /// 横向滑动切换作品，纵向向下轻扫关闭。传输期间不响应。
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 26).onEnded { gesture in
            let delta = gesture.translation
            guard !transfer.busy else { return }
            if abs(delta.width) > max(48, abs(delta.height)) {
                move(delta.width < 0 ? 1 : -1)
            } else if delta.height > 100 && delta.height > abs(delta.width) {
                dismiss()
            }
        }
    }

    /// 列表边界循环，保留当前纯图模式。
    private func move(_ step: Int) {
        selection.preview.move(step, busy: transfer.busy)
    }

    /// 先回显缓存，再获取当前可用规格。只有用户点击下载才会取正式成品。
    private func load() async {
        error = nil
        detail = nil
        let item = work
        if poster == nil { poster = try? await service.cachedArtwork(item.thumbnailUrl, pixels: 720) }
        do {
            let current = try await service.detail(for: item)
            try Task.checkCancellation()
            detail = current
            let previews = [current.poster(for: item), item.thumbnailUrl].compactMap { $0 }
            for url in previews {
                if let image = try? await service.artwork(url, pixels: 2048), !Task.isCancelled {
                    poster = image
                    return
                }
                try Task.checkCancellation()
            }
            error = "无法加载预览"
        } catch {
            if !Task.isCancelled { self.error = YunYuError.message(for: error) }
        }
    }
}
