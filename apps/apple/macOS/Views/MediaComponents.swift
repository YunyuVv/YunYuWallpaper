import AppKit
import SwiftUI

// ThumbnailView：列表行共用静态缩略图，视频封面不启动播放器。
struct ThumbnailView: View {
    let item: MediaItem
    var body: some View { MediaThumbnailView(item: item, maximumPixelSize: 128) }
}

// MediaCard：图片优先的素材卡片，保持原比例，悬停或键盘聚焦时展示操作。
struct MediaCard: View {
    let item: MediaItem
    let isSelected: Bool
    let isActive: Bool
    let isGalleryStyle: Bool
    let onApply: (() -> Void)?
    let onShowDetail: ((MediaItem) -> Void)?
    let onToggleFavorite: (() -> Void)?
    let isKeyboardFocused: Bool
    @State private var isHovering = false
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.system

    // init：键盘聚焦与鼠标悬停共享信息层。
    init(item: MediaItem, isSelected: Bool, isActive: Bool = false, isGalleryStyle: Bool = false,
         onApply: (() -> Void)? = nil, onShowDetail: ((MediaItem) -> Void)? = nil,
         onToggleFavorite: (() -> Void)? = nil, isKeyboardFocused: Bool = false) {
        self.item = item
        self.isSelected = isSelected
        self.isActive = isActive
        self.isGalleryStyle = isGalleryStyle
        self.onApply = onApply
        self.onShowDetail = onShowDetail
        self.onToggleFavorite = onToggleFavorite
        self.isKeyboardFocused = isKeyboardFocused
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(16 / 10, contentMode: .fit)
                .overlay {
                    ZStack {
                        MediaThumbnailView(item: item)
                        if isHovering && item.type == .video { WallpaperHoverVideo(item: item).id(item.id) }
                        if isGalleryStyle && (isHovering || isKeyboardFocused) {
                            galleryOverlay.transition(.opacity)
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if item.type == .video && !isHovering && !isKeyboardFocused {
                        Label(videoDuration ?? "视频", systemImage: "play.fill")
                            .font(.caption2).padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.black.opacity(0.5), in: .capsule)
                            .foregroundStyle(.white).padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if isActive { activeBadge.padding(8) }
                }
                .clipShape(.rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(isSelected || isKeyboardFocused ? ThemeColor.color(from: themeColorHex) : Color.clear, lineWidth: isSelected || isKeyboardFocused ? 2 : 1)
                }
                .contentShape(.rect(cornerRadius: 10))
                .onHover { hovering in
                    withAnimation(.easeInOut(duration: 0.16)) { isHovering = hovering }
                }
            if !isGalleryStyle {
                Text(item.discoveryTitle).font(.caption).lineLimit(1).foregroundStyle(.primary)
            }
        }
    }

    /// 卡片只使用导入时保存的时长，悬停和滚动不触发新的媒体解码。
    private var videoDuration: String? {
        guard let seconds = item.duration, seconds > 0, seconds < Double(Int.max) else { return nil }
        let total = max(1, Int(seconds.rounded()))
        return String(format: "%ld:%02ld", total / 60, total % 60)
    }

    // activeBadge：使用中状态保持小角标，避免抢占图片的主要视觉区域。
    private var activeBadge: some View {
        Label {
            Text("使用中").foregroundStyle(.white)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
        .font(.caption2)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(.black.opacity(0.55), in: .capsule)
    }

    // galleryOverlay：只在交互时呈现文件名与快捷操作，普通浏览保持图片完整可见。
    private var galleryOverlay: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                Text(item.discoveryTitle)
                    .font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.white)
                HStack(spacing: 8) {
                    if let w = item.width, let h = item.height, w.isFinite, h.isFinite, min(w, h) > 0 {
                        Text(String(format: "%.0f × %.0f", w, h))
                    } else {
                        Text(item.type == .video ? "视频" : "图片")
                    }
                    if item.type == .video, let videoDuration { Text(videoDuration) }
                }
                .font(.caption.monospacedDigit()).lineLimit(1).foregroundStyle(.white.opacity(0.9))
                HStack(spacing: 8) {
                    if let onApply {
                        Button("设为壁纸", action: onApply).buttonStyle(.borderedProminent).controlSize(.small).lineLimit(1)
                    }
                    if let onShowDetail {
                        Button("详情", systemImage: "arrow.up.left.and.arrow.down.right") { onShowDetail(item) }
                            .labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.small).help("大图预览")
                    }
                    if let onToggleFavorite {
                        Button(action: onToggleFavorite) {
                            Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                                .foregroundStyle(item.isFavorite ? Color.pink : Color.white)
                        }
                        .buttonStyle(.bordered).controlSize(.small)
                        .help(item.isFavorite ? "取消收藏" : "收藏")
                        .accessibilityLabel(item.isFavorite ? "取消收藏" : "收藏")
                    }
                }
            }
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.46), .clear], startPoint: .bottom, endPoint: .top))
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
