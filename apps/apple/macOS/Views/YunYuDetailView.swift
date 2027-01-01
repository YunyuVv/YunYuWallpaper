import AppKit
import SwiftData
import SwiftUI

/// 弹窗只持有浏览顺序和控件显隐，单张图片的任务和下载状态随作品一起销毁。
struct YunYuDetailView: View {
    @State private var preview: YunYuPreview
    @State private var clean = false
    @Environment(\.hoverPlayback) private var hover
    @State private var desktop: Bool
    let service: YunYuCatalogService
    let onApply: (MediaItem) -> Void
    let target: YunYuDisplayTarget
    let preferVideo: Bool

    /// 用打开时的列表初始化，不随收藏、搜索或后台刷新重新定位。
    init(selection: YunYuPreview, service: YunYuCatalogService, onApply: @escaping (MediaItem) -> Void,
         target: YunYuDisplayTarget = YunYuDisplayTarget(), desktop: Bool = false, preferVideo: Bool = false) {
        _desktop = State(initialValue: desktop)
        _preview = State(initialValue: selection)
        self.service = service
        self.onApply = onApply
        self.target = target
        self.preferVideo = preferVideo
    }

    var body: some View {
        YunYuDetailPage(preview: preview, service: service, onApply: onApply, target: target,
                        preferVideo: preferVideo, clean: $clean, desktop: $desktop) {
            preview.move($0, busy: $1)
        }
        .id(preview.current.id)
        .frame(minWidth: 400, idealWidth: 1040, minHeight: 330, idealHeight: 585)
        .presentationSizing(.fitted)
        .preferredColorScheme(.dark)
        .onAppear { hover?.stop(); target.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            target.refresh()
        }
    }
}

/// 预览层铺满窗口，原图等比完整显示。网络校验通过后才开放保存和设置操作。
private struct YunYuDetailPage: View {
    let preview: YunYuPreview
    let service: YunYuCatalogService
    let onApply: (MediaItem) -> Void
    let target: YunYuDisplayTarget
    let preferVideo: Bool
    @Binding var clean: Bool
    @Binding var desktop: Bool
    @State private var captionHeight: CGFloat = 110
    @State private var manualVersion = false
    let move: (Int, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var favorites: [YunYuFavorite]
    @State private var detail: YunYuDetail?
    @State private var versionID = ""
    @State private var retry = 0
    @State private var recommendedID = ""
    @State private var transfer = YunYuTransfer()
    @State private var video = YunYuVideoPreview()
    @Environment(\.activeWallpaperURL) private var activeURL
    @State private var failure: String?
    @State private var image: NSImage?
    @State private var imageURL: URL?
    @State private var imageFailed = false
    @State private var imageRetry = 0

    private var work: YunYuWork { preview.current }
    private var selected: YunYuAsset? { detail?.versions.first { $0.id == versionID } }
    private var artwork: URL? {
        guard let detail, let selected else { return nil }
        let role = selected.isVideo ? "video_cover" : "preview"
        return detail.assets.first { $0.role == role }?.url ?? work.thumbnailUrl
    }
    private var busy: Bool { transfer.request != nil }
    private var ready: Bool { artwork != nil && artwork == imageURL && !busy }

    /// 重试和版本切换共用同一任务，避免旧预览覆盖新选择。
    private struct ImageRequest: Equatable {
        let url: URL?
        let retry: Int
    }

    var body: some View {
        let margins = hidden ? EdgeInsets() : EdgeInsets(top: 66, leading: 14, bottom: max(72, captionHeight - 20), trailing: 14)
        ZStack {
            Color(white: 0.045)
                .overlay {
                    if image != nil || video.player != nil {
                        WallpaperPreviewStage(desktop: desktop, screen: target.screen, insets: margins) { size in
                            let mode: FitMode = desktop ? target.fitMode : .fit
                            if let image {
                                let original = selected.map { CGSize(width: $0.width, height: $0.height) } ?? image.size
                                WallpaperPreviewImage(image: image, original: original, mode: mode, screenSize: size)
                            }
                            if video.player != nil {
                                YunYuVideoLayer(preview: video, fit: mode)
                                    .opacity(video.started ? 1 : 0)
                                    .allowsHitTesting(false)
                            }
                        }
                    } else if failure == nil && !imageFailed {
                        ProgressView()
                    } else {
                        Image(systemName: "photo.badge.exclamationmark").font(.largeTitle)
                    }
                }
                .contentShape(.rect)
                .onTapGesture { toggleControls() }
                .accessibilityLabel(work.title)
            if preview.works.count > 1 {
                HStack {
                    arrow(-1)
                    Spacer()
                    arrow(1)
                }.padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                toolbar
                Spacer(minLength: 4)
                caption.disabled(hidden)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { captionHeight = $0 }
            }
        }
        .foregroundStyle(.white)
        .task(id: retry) { await loadDetail() }
        .task(id: ImageRequest(url: artwork, retry: imageRetry)) { await loadArtwork() }
        .task(id: ready) { await warmNeighbor() }
        .onChange(of: target.pixelSizes) { targetChanged() }
        .onChange(of: target.selectedIDs) { targetChanged() }
        .onChange(of: target.screenID) { targetChanged() }
        .onChange(of: target.fitMode) { updateRecommendation() }
        .onChange(of: busy) { if !busy { updateRecommendation() } }
        .onChange(of: scenePhase) { if scenePhase != .active { video.stop() } }
        .onDisappear { video.stop(); transfer.cancel() }
    }

    /// 拔出或切换显示器时，未完成的设置不得落到新的屏幕组合上。单独保存不受影响。
    private func targetChanged() {
        if transfer.request?.intent == .apply { transfer.cancel() }
        updateRecommendation()
    }

    /// 用户主动隐藏界面后保留方向键、空格和退出键，传输与错误始终显示。
    private var canHide: Bool {
        !busy && failure == nil && !imageFailed && transfer.failure == nil && video.phase != .failed && video.phase != .loading
    }
    private var hidden: Bool { clean && canHide }

    /// 通过点击画面或空格切换纯图模式，遵守减少动态效果设置。
    private func toggleControls() {
        guard canHide else { return }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { clean = !clean }
    }

    /// 左右箭头和键盘使用相同的切换规则，正在下载时不切换作品。
    private func arrow(_ step: Int) -> some View {
        control(step < 0 ? "上一张" : "下一张", symbol: step < 0 ? "chevron.left" : "chevron.right") {
            move(step, busy)
        }
        .keyboardShortcut(step < 0 ? .leftArrow : .rightArrow, modifiers: [])
        .disabled(busy)
        .opacity(hidden || busy ? 0 : 1)
        .allowsHitTesting(!hidden && !busy)
    }

    /// 圆形按钮保持可点击区域与图标提示一致。
    private func control(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34).background(.black.opacity(0.42), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    /// 固定顶部导航位置，关闭时先撤销当前作品的下载和桌面应用意图。
    private var toolbar: some View {
        HStack(spacing: 12) {
            control("关闭", symbol: "xmark") { video.stop(); transfer.cancel(); dismiss() }
                .keyboardShortcut(.cancelAction)
            if preview.works.count > 1 {
                ViewThatFits(in: .horizontal) {
                    Text("\(preview.index + 1) / \(preview.works.count)").fixedSize()
                    Text("\(preview.index + 1)/\(preview.works.count)").font(.caption).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
                .font(.callout.monospacedDigit()).shadow(radius: 3).lineLimit(1)
                .layoutPriority(-1)
            }
            Spacer()
            WallpaperPreviewMode(desktop: $desktop, video: selected?.isVideo == true).disabled(hidden)
            WallpaperDisplayControls(target: target, desktop: $desktop, video: selected?.isVideo == true)
                .disabled(hidden || busy)
            YunYuFavoriteButton(work: work, service: service, onImage: true, hovered: true)
                .environment(\.yunYuFavoriteKeys, Set(favorites.map(\.key)))
                .disabled(hidden)
            control(hidden ? "显示操作" : "只看壁纸", symbol: "viewfinder", action: toggleControls)
                .keyboardShortcut(.space, modifiers: []).disabled(!canHide)
        }
        .padding(18)
        .background(LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .bottom))
        .opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
    }

    /// 文字只占底部渐变区域，窄窗口缩短说明并保留来源与操作。
    private var caption: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let detail, let selected, selected.isVideo {
                if video.started && video.duration > 0 {
                    YunYuVideoTimeline(preview: video)
                }
                HStack(spacing: 12) {
                    YunYuVideoControls(preview: video) {
                        video.play(detail: detail, asset: selected, localFile: transfer.localFile, service: service)
                    }.disabled(busy || transfer.inspecting)
                    if !transfer.imported, detail.videoSource(for: selected)?.role == "video_preview" {
                        Button("播放完整视频", systemImage: "play.rectangle") {
                            video.stop()
                            video.play(detail: detail, asset: selected, localFile: nil, service: service, original: true)
                        }
                        .labelStyle(.iconOnly).help("播放完整视频").disabled(busy || transfer.inspecting)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        title
                        Text(videoInfo(selected)).font(.callout.monospacedDigit()).lineLimit(1).opacity(0.9)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    title
                    Text(work.categoryName).font(.callout).opacity(0.85).lineLimit(1)
                }
            }
            if let text = detail?.description, !text.isEmpty { Text(text).lineLimit(2) }
            if let attribution = detail?.attribution, !attribution.isEmpty {
                Text(attribution).font(.caption).lineLimit(1).opacity(0.85)
            }
            if let message = failure ?? transfer.failure { Text(message).lineLimit(2) }
            if imageFailed {
                Button("重新加载预览", systemImage: "arrow.clockwise") { imageRetry += 1 }
                    .keyboardShortcut("r", modifiers: .command)
            }
            if let detail, let selected {
                actions(detail, asset: selected)
            } else if failure == nil {
                ProgressView().controlSize(.small)
            } else {
                Button("重试") { retry += 1 }.keyboardShortcut("r", modifiers: .command)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20).padding(.top, 32)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.56), .black.opacity(0.84)],
                                   startPoint: .top, endPoint: .bottom))
        .opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
    }

    private var title: some View {
        Text(detail?.title ?? work.title).font(.custom("Songti SC Bold", fixedSize: 26)).lineLimit(1)
    }

    /// 时长和帧率来自当前成品的清单，不为展示参数提前加载视频。
    private func videoInfo(_ asset: YunYuAsset) -> String {
        if video.phase == .failed { return "预览失败，点击重试" }
        if video.phase == .loading { return "正在缓冲…" }
        var parts = [work.categoryName]
        if let duration = asset.durationMs, duration > 0 {
            let seconds = max(1, Int((Double(duration) / 1000).rounded()))
            parts.append(String(format: "%ld:%02ld", seconds / 60, seconds % 60))
        }
        if let fps = asset.frameRate, fps.isFinite, fps > 0 {
            parts.append(String(format: "%.0f FPS", fps))
        }
        if transfer.localFile != nil { parts.append("本地") }
        return parts.joined(separator: "  ·  ")
    }

    /// 短暂停留后只预热浏览方向的下一张缩略图，切图、下载和离开都会取消。
    private func warmNeighbor() async {
        guard ready, let next = preview.neighbor else { return }
        do {
            try await Task.sleep(for: .milliseconds(500))
            _ = try await YunYuArtwork.thumbnail(next.thumbnailUrl, service: service, prefetch: true)
        } catch {
            // 预热失败不影响当前作品，也不主动重试。
        }
    }

    /// 优先使用内存缩略图和磁盘海报，详情失败时仍允许浏览，但不能下载或设置。
    private func loadDetail() async {
        failure = nil
        if image == nil {
            image = ThumbnailCache.shared.image(forKey: "yunyu|" + work.thumbnailUrl.absoluteString)
            let cached = await service.cachedPosterURL(for: work)
            if let cached, let bitmap = try? await service.cachedArtwork(cached, pixels: 1600), !Task.isCancelled {
                image = YunYuArtwork.picture(bitmap)
                imageURL = cached
            } else if image == nil, let thumb = try? await service.cachedArtwork(work.thumbnailUrl, pixels: 640),
                      !Task.isCancelled {
                image = YunYuArtwork.picture(thumb)
                imageURL = work.thumbnailUrl
            }
        }
        do {
            try Task.checkCancellation()
            let result = try await service.detail(for: work)
            try Task.checkCancellation()
            detail = result
            updateRecommendation()
        } catch {
            guard !Task.isCancelled else { return }
            failure = YunYuError.message(for: error)
        }
    }

    /// 更换屏幕时同步更新推荐，保留手选规格及正在传输的版本。
    private func updateRecommendation() {
        guard let detail, !busy else { return }
        recommendedID = detail.recommendedVersion(screens: target.pixelSizes, fitMode: target.fitMode,
                                                  preferVideo: preferVideo)?.id ?? ""
        guard !manualVersion, !recommendedID.isEmpty, versionID != recommendedID else { return }
        video.stop()
        transfer = YunYuTransfer()
        versionID = recommendedID
    }

    /// 预览不可用时回退到缩略图，重新获取失败的预览无需重新检查已下载文件。
    private func loadArtwork() async {
        imageFailed = false
        guard let url = artwork, url != imageURL else { return }
        do {
            let bitmap = try await service.artwork(url, pixels: url == work.thumbnailUrl ? 640 : 1600)
            try Task.checkCancellation()
            image = YunYuArtwork.picture(bitmap)
            imageURL = url
        } catch {
            guard !Task.isCancelled else { return }
            if image == nil, url != work.thumbnailUrl,
               let thumb = try? await YunYuArtwork.thumbnail(work.thumbnailUrl, service: service), !Task.isCancelled {
                image = thumb
                imageURL = work.thumbnailUrl
            }
            if !Task.isCancelled { imageFailed = true }
        }
    }

    /// 宽窗口并排显示，紧凑窗口把操作移至第二行，避免挤掉分辨率或取消按钮。
    private func actions(_ detail: YunYuDetail, asset: YunYuAsset) -> some View {
        let job = transfer.request
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                versions(detail, asset: asset).fixedSize()
                Spacer(minLength: 8)
                buttons(asset).fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                versions(detail, asset: asset)
                buttons(asset).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .task(id: asset.id) {
            await transfer.inspect(asset, service: service, context: context)
        }
        .task(id: job) {
            guard let job else { return }
            let displays = target.selectedIDs
            let screenID = target.screenID
            await transfer.run(job, asset: asset, work: work, service: service, context: context) { item in
                guard target.selectedIDs == displays, target.screenID == screenID, target.screen != nil else { return }
                dismiss()
                onApply(item)
            }
        }
    }

    /// 保留手动选版，切换后重新检查对应文件，不把上一版本的下载状态带过来。
    private func versions(_ detail: YunYuDetail, asset: YunYuAsset) -> some View {
        HStack(spacing: 10) {
            if detail.versions.count > 1 {
                Picker("版本", selection: Binding(get: { versionID }, set: { id in
                    guard versionID != id, transfer.request == nil else { return }
                    video.stop()
                    transfer = YunYuTransfer()
                    manualVersion = true
                    versionID = id
                })) {
                    ForEach(detail.versions) { version in
                        Text(versionLabel(version, in: detail)).tag(version.id)
                    }
                }.labelsHidden().disabled(transfer.request != nil).frame(maxWidth: 255)
            } else {
                Text(label(asset))
            }
            Text(ByteCountFormatter.string(fromByteCount: asset.sizeBytes, countStyle: .file))
                .foregroundStyle(.secondary)
        }
    }

    /// 保存和设置都先结束预览，避免同时传输预览流与成品。
    private func buttons(_ asset: YunYuAsset) -> some View {
        HStack(spacing: 12) {
            if transfer.request != nil {
                if transfer.imported || transfer.percent == 100 {
                    Text("正在校验").foregroundStyle(.secondary)
                } else {
                    ProgressView(value: Double(transfer.percent), total: 100).frame(width: 106)
                    Text("\(transfer.percent)%").monospacedDigit()
                }
                Button("取消") { transfer.cancel() }
            } else {
                if transfer.imported {
                    Label("已加入", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                } else {
                    Button(transfer.retryIntent == .save ? "重试下载" : "加入我的壁纸", systemImage: "arrow.down.circle") {
                        video.stop()
                        transfer.start(.save)
                    }
                }
                let applyTitle = asset.isVideo && !transfer.imported ? "下载并设置动态壁纸" : "设为壁纸"
                let current = activeURL != nil && activeURL == transfer.localFile
                Button(current ? "✓ 使用中" : transfer.retryIntent == .apply ? "重试设置" : applyTitle) {
                    video.stop()
                    transfer.start(.apply)
                }
                .buttonStyle(.borderedProminent).disabled(target.screen == nil || current)
            }
        }
    }

    /// 相同尺寸有多份编码时才补充规格名，避免重复显示尺寸。
    private func versionLabel(_ asset: YunYuAsset, in detail: YunYuDetail) -> String {
        let repeated = detail.assets.contains {
            $0.role == asset.role && $0.width == asset.width && $0.height == asset.height && $0.id != asset.id
        }
        let name = repeated ? label(asset) + " · " + asset.variant : label(asset)
        return !asset.isVideo && asset.id == recommendedID ? name + " · 推荐" : name
    }

    /// 用实际像素描述分发规格。
    private func label(_ asset: YunYuAsset) -> String {
        (asset.isVideo ? "视频" : "图片") + " · \(asset.width) × \(asset.height)"
    }
}
