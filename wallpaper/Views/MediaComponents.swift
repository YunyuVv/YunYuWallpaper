import AppKit // NSImage
import SwiftUI // SwiftUI 界面

// ThumbnailView：素材缩略图
struct ThumbnailView: View {
    let item: MediaItem // 素材

    var body: some View { // 视图
        ZStack { // 叠放
            if item.type == .image { // 图片类型
                let thumbnail = MediaAccessService.loadThumbnail(for: item, targetSize: CGSize(width: 48, height: 36)) // 缩略图
                if let image = thumbnail { // 读取成功
                    Image(nsImage: image) // 显示图片
                        .resizable() // 可拉伸
                        .scaledToFill() // 填充
                } else { // 读取失败
                    Rectangle() // 占位背景
                        .fill(.quaternary) // 次级颜色
                    VStack(spacing: 4) { // 垂直布局
                        Image(systemName: "photo") // 图标
                            .foregroundStyle(.secondary) // 次级颜色
                        Text(item.fileURL.lastPathComponent) // 文件名
                            .font(.caption2) // 小字号
                            .foregroundStyle(.secondary) // 次级颜色
                            .lineLimit(1) // 单行
                    }
                }
            } else if item.type == .video { // 视频类型
                VideoPlayerView(item: item, isMuted: true) // 视频缩略预览
                    .clipShape(.rect(cornerRadius: 4)) // 圆角
            } else { // 其他
                Rectangle() // 占位背景
                    .fill(.quaternary) // 次级颜色
                Image(systemName: "photo") // 图标
                    .foregroundStyle(.secondary) // 次级颜色
            }
        }
    }
}

// MediaCard：网格布局使用的卡片视图
struct MediaCard: View {
    let item: MediaItem
    let isSelected: Bool
    let isActive: Bool
    let isGalleryStyle: Bool
    let onApply: (() -> Void)?
    let onShowDetail: ((MediaItem) -> Void)?
    let onToggleFavorite: (() -> Void)?
    @State private var isHovering = false

    init(
        item: MediaItem,
        isSelected: Bool,
        isActive: Bool = false,
        isGalleryStyle: Bool = false,
        onApply: (() -> Void)? = nil,
        onShowDetail: ((MediaItem) -> Void)? = nil,
        onToggleFavorite: (() -> Void)? = nil
    ) { // 初始化
        self.item = item // 素材
        self.isSelected = isSelected // 选中态
        self.isActive = isActive // 使用中态
        self.isGalleryStyle = isGalleryStyle // 画廊样式
        self.onApply = onApply // 快捷设置
        self.onShowDetail = onShowDetail // 快捷详情
        self.onToggleFavorite = onToggleFavorite // 快捷收藏
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if item.type == .image {
                    let thumbnail = MediaAccessService.loadThumbnail(for: item, targetSize: CGSize(width: 240, height: 160))
                    if let image = thumbnail {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(height: 140)
                            .clipped()
                    } else {
                        placeholder
                    }
                } else if item.type == .video {
                    VideoPlayerView(item: item, isMuted: true)
                        .frame(height: 140)
                } else {
                    placeholder
                }

                if isGalleryStyle && isHovering { // 悬停信息层
                    galleryOverlay // 图片优先：默认隐藏信息，悬停再显示
                        .transition(.opacity)
                }

                if isActive { // 当前使用中
                    activeBadge // 使用中角标
                }

                if isSelected {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: 2)
                        .padding(1)
                }
            }
            .clipShape(.rect(cornerRadius: 22, style: .continuous)) // 四角椭圆
            .glassSelectionRing(isSelected, cornerRadius: 22) // 选中态
            .contentShape(.rect(cornerRadius: 22, style: .continuous))
            .onHover { hovering in // 悬停态
                withAnimation(.easeInOut(duration: 0.16)) {
                    isHovering = hovering
                }
            }

            if !isGalleryStyle { // 非画廊模式保留底部文件名
                Text(item.fileURL.lastPathComponent)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
            }
        }
        .animation(Glass.animation, value: isSelected)
        .animation(Glass.animation, value: isActive)
    }

    private var activeBadge: some View { // 使用中角标
        VStack {
            HStack {
                Spacer()
                Label("使用中", systemImage: "checkmark.circle.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(.green.opacity(0.9), in: Capsule())
                    .foregroundStyle(.white)
                    .padding(10)
            }
            Spacer()
        }
    }

    private var galleryOverlay: some View { // 画廊悬停信息层
        VStack {
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Text(item.fileURL.lastPathComponent)
                    .font(.headline)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    Label(item.type == .video ? "视频" : "图片", systemImage: item.type == .video ? "film" : "photo")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.9))
                    if item.isFavorite {
                        Label("已收藏", systemImage: "heart.fill")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                HStack(spacing: 10) {
                    if let onApply {
                        Button("设为壁纸") { onApply() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    if let onShowDetail {
                        Button("详情") { onShowDetail(item) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if let onToggleFavorite {
                        Button(item.isFavorite ? "取消收藏" : "收藏") { onToggleFavorite() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [.black.opacity(0.78), .black.opacity(0.46), .clear],
                    startPoint: .bottom,
                    endPoint: .top
                )
            )
        }
    }

    private var placeholder: some View {
        ZStack {
            Rectangle().fill(.quaternary)
            Image(systemName: item.type == .video ? "film" : "photo")
                .foregroundStyle(.secondary)
        }
    }
}

// TiledImageView：使用 AppKit 的 patternImage 做原生平铺
struct TiledImageView: NSViewRepresentable {
    let image: NSImage // 平铺图片

    func makeNSView(context: Context) -> NSView { // 创建视图
        let view = NSView() // 创建 NSView
        view.wantsLayer = true // 启用图层
        view.layer?.backgroundColor = NSColor(patternImage: image).cgColor // 平铺背景
        return view // 返回视图
    }

    func updateNSView(_ nsView: NSView, context: Context) { // 更新视图
        nsView.layer?.backgroundColor = NSColor(patternImage: image).cgColor // 更新平铺
    }
}
