import AppKit
import ImageIO
import UniformTypeIdentifiers
import SwiftUI
import SwiftData

// MediaDetailView：一个预览窗口连续浏览整个分区，切换素材只替换媒体内容。
struct MediaDetailView: View {
    let selection: GalleryPreview
    @Binding var fitMode: FitMode
    @Binding var selectedScreenID: String
    @Binding var isSettingWallpaper: Bool
    let onApply: (MediaItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var cursor: Int?
    @State private var desktopOverride: Bool?
    private var desktop: Bool { desktopOverride ?? selection.startsOnDesktop }
    @State private var showInfo = false
    @State private var controls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var idleDeadline = ContinuousClock.now
    @State private var viewHeight: CGFloat = 650
    @State private var screens = ScreenHelper.screenOptions()
    private var index: Int { cursor ?? selection.index }
    private var item: MediaItem { selection.items[index] }
    private var target: NSScreen? {
        selectedScreenID == "all" ? NSScreen.main : ScreenHelper.screenByID(selectedScreenID)
    }

    var body: some View {
        ZStack {
            Color(white: 0.055)
            stage
            VStack(spacing: 0) {
                topBar
                Spacer()
                if selection.items.count > 1 {
                    HStack {
                        arrow(-1)
                        Spacer()
                        arrow(1)
                    }.padding(.horizontal, 16)
                }
                Spacer()
                bottomBar
            }
            .foregroundStyle(.white)
            .opacity(controls || showInfo || voiceOver ? 1 : 0)
            .allowsHitTesting(controls || showInfo || voiceOver)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: controls)
        }
        .frame(minWidth: 580, idealWidth: 1040, minHeight: 400, idealHeight: 650)
        .presentationSizing(.fitted)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { viewHeight = $0 }
        .onContinuousHover { phase in
            if case .active(let point) = phase { reveal(at: point) }
        }
        .onAppear { reveal() }
        .onDisappear { hideTask?.cancel(); hideTask = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = ScreenHelper.screenOptions()
        }
        .onChange(of: showInfo) { reveal() }
    }

    // reveal：指针在画面上静止后淡出控件，不在菜单或信息面板操作中隐藏。
    private func reveal(at point: CGPoint? = nil) {
        if !controls { controls = true }
        let overImage = point.map { $0.y > 64 && $0.y < viewHeight - 80 } ?? true
        guard !showInfo, !voiceOver, overImage else {
            hideTask?.cancel()
            hideTask = nil
            return
        }
        idleDeadline = .now + .seconds(3)
        guard hideTask == nil else { return }
        hideTask = Task {
            while !Task.isCancelled && ContinuousClock.now < idleDeadline {
                do { try await Task.sleep(until: idleDeadline, clock: .continuous) } catch { return }
            }
            guard !Task.isCancelled else { return }
            controls = false
            hideTask = nil
        }
    }

    private var stage: some View {
        let screenSize = target?.frame.size ?? CGSize(width: 1440, height: 900)
        let ratio = screenSize.width / max(1, screenSize.height)
        return GeometryReader { proxy in
            let normal = item.type == .video ? (item.width ?? 16) / max(1, item.height ?? 9) : proxy.size.width / max(1, proxy.size.height)
            Color.black
            .aspectRatio(desktop ? ratio : normal, contentMode: .fit)
            .overlay {
                if item.type == .video {
                    VideoPlayerView(item: item, isMuted: true, insideScrollView: false)
                        .id(item.id)
                } else {
                    GalleryImage(item: item, mode: desktop ? fitMode : .fit, screenSize: screenSize)
                        .id(item.id)
                }
            }
            .overlay { if desktop { DesktopChromePreview().allowsHitTesting(false) } }
            .clipped()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            iconButton("关闭", "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
            if selection.items.count > 1 {
                Text("\(index + 1) / \(selection.items.count)").font(.callout.monospacedDigit())
            }
            Spacer()
            iconButton(desktop ? "查看原图" : "模拟桌面", desktop ? "photo" : "menubar.dock.rectangle") {
                desktopOverride = !desktop
                reveal()
            }
            iconButton(item.isFavorite ? "取消收藏" : "收藏", item.isFavorite ? "heart.fill" : "heart") {
                item.isFavorite.toggle()
                try? context.save()
            }
            iconButton("信息与编辑", "info.circle") { showInfo.toggle() }
                .popover(isPresented: $showInfo, arrowEdge: .bottom) {
                    MediaInspector(item: item).foregroundStyle(.primary)
                }
        }
        .padding(18)
        .background(LinearGradient(colors: [.black.opacity(0.54), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var bottomBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.fileURL.deletingPathExtension().lastPathComponent)
                    .font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 10) {
                    Text(item.type == .video ? "动态壁纸" : "图片")
                    if let width = item.width, let height = item.height {
                        Text(verbatim: "\(Int(width)) × \(Int(height))")
                    }
                }.font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("显示器", selection: $selectedScreenID) {
                Text("所有屏幕").tag("all")
                ForEach(screens) { screen in Text(screen.title).tag(screen.id) }
                if selectedScreenID != "all" && target == nil { Text("已断开").tag(selectedScreenID) }
            }.labelsHidden().frame(width: 126)
            if item.type == .image {
                Picker("适配模式", selection: $fitMode) {
                    ForEach(FitMode.allCases, id: \.self) { mode in Text(mode.displayName).tag(mode) }
                }
                .labelsHidden().frame(width: 124)
                .onChange(of: fitMode) { desktopOverride = true }
            }
            Button {
                onApply(item)
            } label: {
                Text(isSettingWallpaper ? "设置中…" : "设为壁纸")
                    .font(.headline).padding(.horizontal, 17).frame(height: 34)
                    .foregroundStyle(.black).background(.white, in: Capsule())
            }
            .buttonStyle(.plain).disabled(isSettingWallpaper || target == nil)
        }
        .environment(\.colorScheme, .dark)
        .padding(22).padding(.top, 36)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.83)], startPoint: .top, endPoint: .bottom))
    }

    // iconButton：保持覆盖按钮的命中区域与辅助功能标签一致。
    private func iconButton(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.body.weight(.semibold))
                .frame(width: 34, height: 34).background(.black.opacity(0.38), in: Circle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }

    // arrow：导航使用打开时的有序快照，不重新查询整个素材库。
    private func arrow(_ step: Int) -> some View {
        iconButton(step < 0 ? "上一张" : "下一张", step < 0 ? "chevron.left" : "chevron.right") {
            cursor = (index + step + selection.items.count) % selection.items.count
            reveal()
        }.keyboardShortcut(step < 0 ? .leftArrow : .rightArrow, modifiers: [])
    }
}

// DesktopChromePreview：仅模拟菜单栏和 Dock 对画面的占用，不截屏或读取其他应用。
private struct DesktopChromePreview: View {
    private let symbols = ["safari.fill", "message.fill", "envelope.fill", "photo.fill", "music.note", "gearshape.fill"]
    private let colors: [Color] = [.blue, .green, .cyan, .orange, .pink, .gray]

    var body: some View {
        VStack {
            HStack(spacing: 12) {
                Image(systemName: "apple.logo")
                Text("访达").bold()
                Text("文件")
                Text("编辑")
                Text("显示")
                Spacer()
                Image(systemName: "wifi")
                Image(systemName: "battery.100percent")
                Text(Date.now, format: .dateTime.hour().minute())
            }
            .font(.caption2).foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 22).background(.black.opacity(0.24))
            Spacer()
            HStack(spacing: 6) {
                ForEach(Array(symbols.enumerated()), id: \.element) { i, symbol in
                    Image(systemName: symbol).font(.caption).foregroundStyle(.white)
                        .frame(width: 25, height: 25).background(colors[i], in: .rect(cornerRadius: 6))
                }
            }
            .padding(6).background(.white.opacity(0.35), in: .rect(cornerRadius: 11)).padding(.bottom, 6)
        }
        .accessibilityHidden(true)
    }
}

// GalleryImage：详情图按预览需要在后台缩采样，切换时取消旧请求，原图只读。
private struct GalleryImage: View {
    let item: MediaItem
    let mode: FitMode
    let screenSize: CGSize
    @State private var image: NSImage?
    @State private var errorMessage: String?

    var body: some View {
        GeometryReader { proxy in
            Group {
                if let image {
                    let scale = max(0.001, proxy.size.width / max(1, screenSize.width))
                    let original = CGSize(width: item.width ?? image.size.width, height: item.height ?? image.size.height)
                    switch mode {
                    case .fill: Image(nsImage: image).resizable().scaledToFill()
                    case .fit: Image(nsImage: image).resizable().scaledToFit()
                    case .stretch: Image(nsImage: image).resizable()
                    case .center:
                        Image(nsImage: image).resizable().frame(width: original.width * scale, height: original.height * scale)
                    case .tile:
                        Canvas { canvas, size in
                            let tile = Image(nsImage: image)
                            let rect = CGRect(x: (size.width - original.width * scale) / 2,
                                              y: (size.height - original.height * scale) / 2,
                                              width: original.width * scale, height: original.height * scale)
                            let transform = CGAffineTransform(scaleX: rect.width / max(1, image.size.width),
                                                              y: rect.height / max(1, image.size.height))
                            canvas.translateBy(x: rect.minX, y: rect.minY)
                            canvas.concatenate(transform)
                            let visible = CGRect(origin: .zero, size: size).offsetBy(dx: -rect.minX, dy: -rect.minY)
                            canvas.fill(Path(visible.applying(transform.inverted())), with: .tiledImage(tile))
                        }
                    }
                } else if let errorMessage {
                    ContentUnavailableView(errorMessage, systemImage: "photo.badge.exclamationmark")
                        .foregroundStyle(.white)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .task(id: item.fileURL) {
            errorMessage = nil
            image = nil
            do {
                let token = try MediaAccessService.beginAccess(for: item)
                defer { token.stopAccess() }
                let result = try await GalleryImageDecoder.shared.decode(token.url)
                try Task.checkCancellation()
                image = NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
            } catch is CancellationError {
            } catch {
                errorMessage = "无法预览图片"
                LogCenter.log("[预览] 图片读取失败：\(error.localizedDescription)", level: .warning)
            }
        }
    }

}

// GalleryImageDecoder：串行缩采样详情大图，快速切图时跳过已取消的排队请求。
private actor GalleryImageDecoder {
    static let shared = GalleryImageDecoder()

    // decode：限制单张预览的解码尺寸，跨隔离边界仅传递 URL 和不可变位图。
    func decode(_ url: URL) throws -> CGImage {
        try Task.checkCancellation()
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                         kCGImageSourceCreateThumbnailWithTransform: true,
                                         kCGImageSourceShouldCacheImmediately: true,
                                         kCGImageSourceThumbnailMaxPixelSize: 2560]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }
}

// MediaInspector：仅在用户打开信息面板时显示文件信息和低频编辑操作。
private struct MediaInspector: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var item: MediaItem

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.fileURL.lastPathComponent).font(.headline).lineLimit(2)
                Text(item.createdAt, format: .dateTime.year().month().day()).foregroundStyle(.secondary)
                infoPathRow
                ForEach(infoItems) { info in infoRow(title: info.title, value: info.value) }
                Divider()
                ratingEditor
                tagsEditor
                Button("重新授权文件") { reselectFile() }
            }.padding(18)
        }.frame(width: 344, height: 460)
    }
    private func formatDuration(_ duration: Double) -> String { // 格式化时长
        let total = Int(duration) // 总秒数
        let minutes = total / 60 // 分钟
        let seconds = total % 60 // 秒
        return String(format: "%d:%02d", minutes, seconds) // 返回字符串
    }

    private func byteCount(_ bytes: Int64) -> String { // 格式化文件大小
        let formatter = ByteCountFormatter() // 创建格式化器
        formatter.allowedUnits = [.useMB, .useGB] // 只显示 MB/GB
        formatter.countStyle = .file // 文件样式
        return formatter.string(fromByteCount: bytes) // 返回字符串
    }

    private struct InfoItem: Identifiable { // 信息项
        var id: String { title }
        let title: String
        let value: String
    }

    private var infoItems: [InfoItem] { // 图片/视频展示不同内容
        var items: [InfoItem] = []
        if let resolutionText {
            items.append(.init(title: "分辨率", value: resolutionText))
        }
        if item.type == .video, let durationText {
            items.append(.init(title: "时长", value: durationText))
        }
        if item.type == .video, let frameRateText {
            items.append(.init(title: "帧率", value: frameRateText))
        }
        if let sizeText {
            items.append(.init(title: "大小", value: sizeText))
        }
        if let lastUsedText {
            items.append(.init(title: "最近使用", value: lastUsedText))
        }
        return items
    }

    private func infoRow(title: String, value: String) -> some View { // 信息行
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline)
        }
    }

    private var infoPathRow: some View { // 路径行
        VStack(alignment: .leading, spacing: 8) {
            Text("路径")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(item.fileURL.path)
                .font(.subheadline)
                .textSelection(.enabled)
            HStack(spacing: 8) {
                Button {
                    openInFinder()
                } label: {
                    Label("打开所在文件夹", systemImage: "folder")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)


                Button {
                    copyPath()
                } label: {
                    Label("复制路径", systemImage: "doc.on.doc")
                        .font(.subheadline)
                }
                .buttonStyle(.plain)

            }
        }
    }

    private var resolutionText: String? { // 分辨率文本
        guard let width = item.width, let height = item.height else { return nil } // 无尺寸
        return "\(Int(width)) × \(Int(height))" // 尺寸文本
    }

    private var durationText: String? { // 时长文本
        guard let duration = item.duration else { return nil } // 无时长
        return formatDuration(duration) // 格式化
    }

    private var sizeText: String? { // 大小文本
        guard let sizeBytes = item.sizeBytes else { return nil } // 无大小
        return byteCount(sizeBytes) // 格式化
    }

    private var frameRateText: String? { // 帧率文本
        guard let frameRate = item.frameRate, frameRate > 0 else { return nil } // 无帧率
        return String(format: "%.2f fps", frameRate) // 帧率
    }

    private var lastUsedText: String? { // 最近使用
        guard let lastUsedAt = item.lastUsedAt else { return nil } // 无记录
        return chineseDateFormatter.string(from: lastUsedAt) // 中国格式
    }

    private var ratingEditor: some View { // 评分编辑
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("评分")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
            TextField("0-5", value: $item.rating, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 64, height: 26)
                .onChange(of: item.rating) { _, newValue in
                    if newValue < 0 { item.rating = 0 }
                    if newValue > 5 { item.rating = 5 }
                }
        }
    }

    private var tagsEditor: some View { // 标签编辑
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("标签")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .leading)
            TextField("逗号分隔", text: $item.tags)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240, height: 26)
        }
    }

    private var chineseDateFormatter: DateFormatter { // 中国日期格式
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }

    private func reselectFile() { // 重新选择文件
        let panel = NSOpenPanel() // 打开面板
        panel.canChooseFiles = true // 可选文件
        panel.canChooseDirectories = false // 不选目录
        panel.allowsMultipleSelection = false // 单选
        if item.type == .image { // 图片
            panel.allowedContentTypes = [.image] // 允许图片
        } else if item.type == .video { // 视频
            panel.allowedContentTypes = [.movie] // 允许视频
        }
        if panel.runModal() == .OK, let url = panel.url { // 用户选择
            Task { @MainActor in
                do {
                    try await MediaImportService.updateItem(item, from: url) // 等待素材信息更新完成
                    try? modelContext.save() // 保存
                    LogCenter.log("[权限] 重新授权成功：\(url.lastPathComponent)") // 日志
                } catch {
                    LogCenter.log("[权限] 重新授权失败：\(error.localizedDescription)", level: .error) // 日志
                }
            }
        }
    }

    private func openInFinder() { // 打开所在文件夹
        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
    }

    private func copyPath() { // 复制路径
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(item.fileURL.path, forType: .string)
    }
}
