import SwiftUI
import SwiftData

/// 按收藏时的目标设备分组，仍可查看和移除已从图库下架的记录。
struct FavoriteSections: View {
    let favorites: [YunYuFavorite]
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        let local = works(gallery.native)
        let desktop = works(gallery.desktop)
        if local.isEmpty && desktop.isEmpty {
            ContentUnavailableView("还没有收藏", systemImage: "heart")
                .padding(.top, 90)
            Button("浏览图库") { gallery.show(.home) }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)
        } else {
            section(local, service: gallery.native)
            section(desktop, service: gallery.desktop)
        }
    }

    /// 按图库来源隔离收藏，变更调试地址不混入其他来源。
    private func works(_ source: YunYuCatalogService) -> [YunYuWork] {
        favorites.compactMap { $0.source == source.favoriteSource ? $0.work : nil }
    }

    /// 详情顺序只包含当前分组，防止翻页后错用另一规格。
    @ViewBuilder private func section(_ works: [YunYuWork], service: YunYuCatalogService) -> some View {
        if !works.isEmpty {
            Label(service.target.label + "壁纸", systemImage: service.target.icon).font(.headline)
            WorkGrid(works: works, service: service)
        }
    }
}

/// 精选区分页手动滚动，屏外作品不自动下载成品。
struct FeaturedStrip: View {
    let works: [YunYuWork]
    let queue: [YunYuWork]
    @Environment(MobileGallery.self) private var gallery
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var current: String?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(works) { work in
                    WorkCard(work: work, items: queue, service: gallery.service, featured: true)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .frame(height: sizeClass == .regular ? 354 : 260)
        .scrollPosition(id: $current)
        .scrollTargetBehavior(.paging)
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottomTrailing) {
            if works.count > 1 {
                let number = works.firstIndex { $0.id == current } ?? 0
                Text("\(number + 1) / \(works.count)").font(.caption.bold())
                    .monospacedDigit().foregroundStyle(.white)
                    .padding(8).background(.black.opacity(0.45), in: .capsule).padding(14)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// 根据可用宽度自动调整列数，按素材规格决定卡片比例。
struct WorkGrid: View {
    let works: [YunYuWork]
    let service: YunYuCatalogService
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let minimum: CGFloat = sizeClass == .regular ? 196 : 135
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 12)], spacing: 14) {
            ForEach(works) { work in
                WorkCard(work: work, items: works, service: service, featured: false)
                    .aspectRatio(service.target == .phone ? 0.59 : service.target == .tablet ? 0.8 : 1.28, contentMode: .fit)
            }
        }
    }
}

/// 预览和收藏是独立点击目标，避免嵌套按钮和重复打开预览。
private struct WorkCard: View {
    let work: YunYuWork
    let items: [YunYuWork]
    let service: YunYuCatalogService
    let featured: Bool
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button {
                gallery.open(work, in: items, via: service)
            } label: {
                Artwork(url: work.thumbnailUrl, service: service, pixels: featured ? 1440 : 720,
                        feature: featured ? work : nil)
                    .overlay(alignment: .bottomLeading) {
                        LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                            .frame(maxHeight: featured ? 140 : 84)
                        VStack(alignment: .leading, spacing: 4) {
                            if featured {
                                Text(work.categoryName).font(.subheadline.weight(.medium))
                            }
                            HStack(spacing: 5) {
                                if work.hasVideo { Image(systemName: "play.circle.fill") }
                                Text(work.title).lineLimit(featured ? 2 : 1)
                            }.font(featured ? .title2.bold() : .subheadline.weight(.semibold))
                        }
                        .padding(.trailing, featured ? 52 : 0)
                        .padding(featured ? 20 : 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(.white)
                    }
                    .clipShape(.rect(cornerRadius: featured ? 22 : 16))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(work.title)
            .accessibilityIdentifier("work." + work.id)
            HeartButton(work: work, service: service).padding(featured ? 10 : 2)
        }
    }
}

/// 可在卡片和详情中直接收藏，无需先下载。
struct HeartButton: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    var inViewer = false
    @Environment(MobileGallery.self) private var gallery
    @Environment(\.yunYuFavoriteKeys) private var keys
    @Environment(\.modelContext) private var context

    var body: some View {
        let saved = keys.contains(service.favoriteSource + "|" + work.id)
        Button {
            gallery.toggle(work, via: service, context: context)
        } label: {
            Image(systemName: saved ? "heart.fill" : "heart")
                .font(.body.weight(.semibold))
                .foregroundStyle(saved ? .pink : .white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.38), in: .circle)
                .frame(width: 44, height: 44).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "取消收藏" : "收藏壁纸")
        .accessibilityIdentifier(inViewer ? "viewer.heart" : "heart." + work.id)
    }
}

/// 首页和列表共用限尺寸静态预览，失败时始终保留标题和收藏操作。
struct Artwork: View {
    let url: URL
    let service: YunYuCatalogService
    let pixels: Int
    var feature: YunYuWork?
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Color(.tertiarySystemFill)
            .overlay {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else if failed {
                    Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .clipped()
            .task(id: url) { await load() }
    }

    /// 精选主图尝试获取预览规格，海报不可用时退回公开缩略图。
    private func load() async {
        image = nil
        failed = false
        if let feature, let poster = try? await service.posterURL(for: feature),
           let result = try? await service.artwork(poster, pixels: pixels), !Task.isCancelled {
            image = result
            return
        }
        guard !Task.isCancelled else { return }
        let result = try? await service.artwork(url, pixels: pixels)
        guard !Task.isCancelled else { return }
        image = result
        failed = result == nil
    }
}

/// 专题封面显示当前规格下实际发布的作品数量。
struct TopicCell: View {
    let topic: YunYuGroup
    @Environment(MobileGallery.self) private var gallery

    var body: some View {
        Artwork(url: topic.coverUrl, service: gallery.service, pixels: 1200)
            .frame(height: 186)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                HStack {
                    Text(topic.name).font(.title3.bold())
                    Spacer()
                    Text("\(topic.count) 张")
                    Image(systemName: "chevron.right")
                }.foregroundStyle(.white).padding(18)
            }
            .clipShape(.rect(cornerRadius: 20))
    }
}
