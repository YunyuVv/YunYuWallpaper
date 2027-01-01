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
    @Environment(\.linkedFavoriteKeys) private var linked
    @FocusState private var focused: Bool
    @State private var failed = false

    var body: some View {
        let key = service.source + "|" + work.id
        let saved = keys.contains(key) || linked.contains(key)
        let missing = linked.contains(key) && !keys.contains(key)
        let visible = !onImage || saved || hovered || focused
        let title = saved ? "取消收藏" : "收藏"
        Button {
            do {
                try DesktopFavorites.toggle(work, source: service.source, context: context)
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
        .task(id: missing ? key : nil) {
            guard missing else { return }
            do { try DesktopFavorites.repair(work, source: service.source, context: context) }
            catch { LogCenter.log("[云屿图库] 补齐本机收藏失败", level: .warning) }
        }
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
    @Environment(\.browserPage) private var page

    @Environment(\.quickWallpaper) private var quick
    @Environment(\.preferDynamic) private var preferVideo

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
        Button {
            if let page { page.highlighted = "work:" + work.id; focused = true }
            else { open(work) }
        } label: {
            YunYuArtwork(url: work.thumbnailUrl, service: service)
                .overlay {
                    if hovered && work.hasVideo { WallpaperHoverVideo(work: work, service: service).id(work.id) }
                }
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
        .modifier(OnlineCardActions(work: work, service: service, open: open, focused: $focused))
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if hovered || focused {
                    if let quick {
                        let title = preferVideo || !work.hasImage ? "下载并设置动态壁纸" : "下载并设为壁纸"
                        Button {
                            quick.apply(work, preferVideo)
                        } label: {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                                .frame(width: 31, height: 31).background(.black.opacity(0.46), in: .circle)
                        }
                        .buttonStyle(.plain).help(title).accessibilityLabel(title)
                    }
                    Button {
                        open(work)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                            .frame(width: 31, height: 31).background(.black.opacity(0.46), in: .circle)
                    }
                    .buttonStyle(.plain).help("大图预览").accessibilityLabel("大图预览")
                }
                YunYuFavoriteButton(work: work, service: service, onImage: true, hovered: hovered || focused)
            }.padding(9)
        }
        .onHover { hovered = $0 }
        .id("work:" + work.id)
    }
}

/// 收藏列表的在线行只展示缩略图和作品信息，不参与本地文件删除和批量操作。
struct YunYuFavoriteRow: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    let open: (YunYuWork) -> Void
    @Environment(\.browserPage) private var page
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Button {
                if let page { page.highlighted = "work:" + work.id; focused = true }
                else { open(work) }
            } label: {
                HStack(spacing: 12) {
                    YunYuArtwork(url: work.thumbnailUrl, service: service).frame(width: 94)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(work.title).font(.headline).lineLimit(1)
                        Label(work.categoryName, systemImage: "cloud").foregroundStyle(.secondary)
                    }
                    Spacer()
                }.contentShape(.rect)
            }.buttonStyle(.plain)
                .modifier(OnlineCardActions(work: work, service: service, open: open, focused: $focused))
            YunYuFavoriteButton(work: work, service: service)
        }.padding(.vertical, 5)
    }
}

/// 在线行与卡片共用预览、直接设置、键盘焦点和收藏操作，爱心按钮本身不触发打开。
private struct OnlineCardActions: ViewModifier {
    let work: YunYuWork
    let service: YunYuCatalogService
    let open: (YunYuWork) -> Void
    let focused: FocusState<Bool>.Binding
    @Environment(\.browserPage) private var page
    @Environment(\.quickWallpaper) private var quick
    @Environment(\.preferDynamic) private var video
    @Environment(\.modelContext) private var context
    @Environment(\.yunYuFavoriteKeys) private var keys
    @Environment(\.linkedFavoriteKeys) private var linked
    @State private var failed = false

    /// 双击只预览，设置桌面始终需要用户明确选择。
    func body(content: Content) -> some View {
        let id = "work:" + work.id
        let key = service.source + "|" + work.id
        content
            .focusable().focused(focused).focusEffectDisabled()
            .onChange(of: page?.keyboardTarget, initial: true) {
                if page?.keyboardTarget == id { focused.wrappedValue = true }
            }
            .overlay {
                if page?.highlighted == id || focused.wrappedValue {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .onKeyPress(.space) { open(work); return .handled }
            .onKeyPress(.return) { open(work); return .handled }
            .simultaneousGesture(TapGesture(count: 2).onEnded { open(work) })
            .accessibilityAction(named: "大图预览") { open(work) }
            .contextMenu {
                Button("大图预览") { open(work) }
                if let quick {
                    Button(video || !work.hasImage ? "下载并设置动态壁纸" : "下载并设为壁纸") {
                        quick.apply(work, video)
                    }
                }
                Button(keys.contains(key) || linked.contains(key) ? "取消收藏" : "收藏") {
                    do { try DesktopFavorites.toggle(work, source: service.source, context: context) }
                    catch { failed = true }
                }
            }
            .alert("无法保存收藏", isPresented: $failed) { Button("好", role: .cancel) {} }
    }
}
