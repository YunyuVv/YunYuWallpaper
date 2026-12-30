import SwiftData
import SwiftUI

/// 主图、网格及详情共用爱心按钮，未收藏时仅在悬停、键盘聚焦或辅助功能导航时显示。
struct YunYuFavoriteButton: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    var onImage = false
    var hovered = false
    @Environment(\.modelContext) private var context
    @Environment(\.yunYuFavoriteKeys) private var keys
    @FocusState private var focused: Bool
    @State private var failed = false

    var body: some View {
        let saved = keys.contains(service.source + "|" + work.id)
        let visible = !onImage || saved || hovered || focused
        let title = saved ? "取消在线收藏" : "在线收藏"
        Button {
            do {
                try YunYuFavorite.toggle(work, source: service.source, context: context)
            } catch {
                failed = true
                LogCenter.log("[云屿图库] 保存收藏失败", level: .error)
            }
        } label: {
            Image(systemName: saved ? "heart.fill" : "heart")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(saved ? Color.pink : (onImage ? Color.white : Color.primary))
                .frame(width: 31, height: 31)
                .background(.black.opacity(onImage ? 0.43 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .focused($focused)
        .help(title)
        .accessibilityLabel(title + "，" + work.title)
        .opacity(visible ? 1 : 0)
        .alert("无法保存收藏", isPresented: $failed) { Button("好", role: .cancel) {} }
    }
}

/// 在线图库与收藏网格复用相同的详情入口，爱心与打开作品是独立的按钮。
struct YunYuWorkTile: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    var galleryStyle = false
    let open: (YunYuWork) -> Void
    @FocusState private var focused: Bool
    @State private var hovered = false

    /// 只在底边加渐变衬托文字，优先为作品名留出空间。
    private var caption: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(work.title).font(.headline).layoutPriority(1)
            Spacer(minLength: 0)
            Text(work.categoryName).font(.caption).opacity(0.85)
        }
        .lineLimit(1)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .padding(.horizontal, 14).padding(.bottom, 12).padding(.top, 34)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
    }

    var body: some View {
        Button { open(work) } label: {
            YunYuArtwork(url: work.thumbnailUrl, service: service)
                .overlay(alignment: .bottomLeading) {
                    if galleryStyle {
                        HStack(spacing: 6) {
                            Image(systemName: "cloud")
                            if hovered || focused { Text(work.title).lineLimit(1) }
                        }
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(.black.opacity(0.48), in: .capsule)
                        .foregroundStyle(.white).padding(9)
                    } else {
                        caption
                    }
                }
                .overlay(alignment: .topLeading) {
                    if !galleryStyle && work.hasVideo {
                        Label(work.hasImage ? "图片 · 动态" : "动态", systemImage: "play.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).frame(height: 23)
                            .background(.black.opacity(0.56), in: .capsule)
                            .padding(10)
                    }
                }
                .clipShape(.rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(work.title + "，" + work.categoryName + "，" + work.mediaLabel)
        .help(work.title)
        .focused($focused)
        .overlay(alignment: .topTrailing) {
            YunYuFavoriteButton(work: work, service: service, onImage: true, hovered: hovered || focused).padding(9)
        }
        .onHover { hovered = $0 }
    }
}

/// 收藏列表的在线行只展示缩略图和作品信息，不参与本地文件删除和批量操作。
struct YunYuFavoriteRow: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    let open: (YunYuWork) -> Void

    var body: some View {
        HStack {
            Button { open(work) } label: {
                HStack(spacing: 12) {
                    YunYuArtwork(url: work.thumbnailUrl, service: service).frame(width: 94)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(work.title).font(.headline).lineLimit(1)
                        Label(work.categoryName, systemImage: "cloud").foregroundStyle(.secondary)
                    }
                    Spacer()
                }.contentShape(.rect)
            }.buttonStyle(.plain)
            YunYuFavoriteButton(work: work, service: service)
        }.padding(.vertical, 5)
    }
}
