import SwiftUI

/// 推荐页只展示实际发布内容。小图库用连续宽图，作品充足时再分成主图和网格。
struct YunYuRecommendations: View {
    let page: YunYuHome
    let service: YunYuCatalogService
    let width: CGFloat
    let height: CGFloat
    let open: (YunYuWork) -> Void
    let navigate: (YunYuSection, YunYuGroup?) -> Void
    @State private var featuredID: String?

    var body: some View {
        let latest = page.latest.items
        let featured = page.featured
        if featured.isEmpty && latest.count <= 2 {
            let preferred = latest.count == 1 ? width * 0.56 : min(width * 0.47, max(width * 0.28, (height - 106) / 2))
            ForEach(latest) { work in
                YunYuPoster(work: work, service: service, width: width, open: open,
                            trailing: work.id != latest.first?.id)
                    .frame(height: min(500, max(215, preferred)))
            }
        } else {
            let choices = featured.isEmpty ? Array(latest.prefix(1)) : featured
            let index = choices.firstIndex { $0.id == featuredID } ?? 0
            if !choices.isEmpty {
                let work = choices[index]
                let strip = choices.count > 1 && width >= 370 + CGFloat(choices.count) * 82
                YunYuPoster(work: work, service: service, width: width, open: open,
                            featured: !featured.isEmpty, reserve: strip ? CGFloat(choices.count) * 82 + 20 : 0)
                    .frame(height: min(505, max(248, min(width * 0.46, height * 0.61))))
                    .overlay(alignment: strip ? .bottomTrailing : .topTrailing) {
                        if strip {
                            filmstrip(choices, current: work.id)
                        } else if choices.count > 1 {
                            controls(choices, index: index)
                        }
                    }
            }
            let shown = Set(choices.map(\.id))
            let rest = latest.filter { !shown.contains($0.id) }
            if !rest.isEmpty {
                heading("最新上架", section: .library)
                YunYuWorkGrid(works: rest, service: service, width: width, open: open)
            }
        }
        let topics = page.collections.items.filter { $0.id != "featured" }
        if !topics.isEmpty {
            heading("壁纸专题", section: .collections)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(topics) { topic in
                        Button { navigate(.collections, topic) } label: {
                            YunYuTopicTile(topic: topic, service: service)
                                .frame(width: min(325, max(212, width * 0.4)))
                        }.buttonStyle(.plain)
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    /// 宽窗口直接点选精选缩略图，明亮描边表示主图当前展示的作品。
    private func filmstrip(_ works: [YunYuWork], current: String) -> some View {
        HStack(spacing: 10) {
            ForEach(works) { work in
                let active = work.id == current
                Button { featuredID = work.id } label: {
                    YunYuArtwork(url: work.thumbnailUrl, service: service, radius: 7)
                        .frame(width: 66)
                        .opacity(active ? 1 : 0.8)
                        .padding(3)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(active ? 1 : 0.35),
                                                                         lineWidth: active ? 2 : 1)
                        }
                }
                .buttonStyle(.plain).help(work.title)
                .accessibilityLabel("展示" + work.title).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
        .padding(width > 580 ? 28 : 18)
    }

    /// 窄窗口仅保留手动翻页，避免缩略图挤压标题。
    private func controls(_ works: [YunYuWork], index: Int) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1) / \(works.count)").font(.callout.monospacedDigit()).shadow(radius: 3)
            Button("上一张", systemImage: "chevron.left") {
                featuredID = works[(index + works.count - 1) % works.count].id
            }
            Button("下一张", systemImage: "chevron.right") {
                featuredID = works[(index + 1) % works.count].id
            }
        }
        .labelStyle(.iconOnly).buttonStyle(.plain).controlSize(.large)
        .padding(.horizontal, 14).frame(height: 34)
        .foregroundStyle(.white).background(.black.opacity(0.32), in: .capsule)
        .padding(width > 550 ? 24 : 16)
    }

    /// 通过栏目入口浏览不在首页摘要范围内的作品。
    private func heading(_ title: String, section: YunYuSection) -> some View {
        HStack {
            Text(title).font(.title2.bold())
            Spacer()
            Button("查看全部", systemImage: "chevron.right") { navigate(section, nil) }
                .labelStyle(.titleAndIcon).buttonStyle(.plain).foregroundStyle(.secondary)
        }.padding(.top, 6)
    }
}

/// 主图只补取当前作品的中等预览，缺失时回退到缩略图。
private struct YunYuPoster: View {
    let work: YunYuWork
    let service: YunYuCatalogService
    let width: CGFloat
    let open: (YunYuWork) -> Void
    var featured = false
    var trailing = false
    var reserve: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered = false

    var body: some View {
        let inset: CGFloat = width > 580 ? 28 : 18
        Button { open(work) } label: {
            ZStack(alignment: trailing ? .bottomTrailing : .bottomLeading) {
                YunYuArtwork(url: work.thumbnailUrl, service: service, poster: work,
                             framing: featured ? 0.64 : (trailing ? 0.82 : 0.28))
                    .id(work.id)
                    .overlay {
                        if work.hasVideo && hovered { WallpaperHoverVideo(work: work, service: service).id(work.id) }
                    }
                    .scaleEffect(hovered && !reduceMotion ? 1.018 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.26), value: hovered)
                LinearGradient(colors: [.clear, .black.opacity(0.10), .black.opacity(0.52)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: trailing ? .trailing : .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        if featured { Label("精选", systemImage: "sparkles") }
                        if work.hasVideo { Label(work.mediaLabel, systemImage: "play.fill") }
                        Capsule().frame(width: 21, height: 1)
                        Text(work.categoryName).tracking(1.5)
                    }.font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text(work.title)
                        .font(.custom("Songti SC Bold", fixedSize: width > 580 ? 35 : 27))
                        .tracking(2).lineLimit(1)
                }
                .shadow(color: .black.opacity(0.4), radius: 5, y: 1)
                .padding(inset).padding(.trailing, featured ? reserve : 0)
                if !featured {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .medium))
                        .frame(width: 35, height: 35)
                        .background(.black.opacity(hovered ? 0.38 : 0.2), in: .circle)
                        .overlay { Circle().strokeBorder(.white.opacity(0.52)) }
                        .opacity(hovered || focused ? 1 : 0)
                        .padding(inset).frame(maxWidth: .infinity, alignment: trailing ? .leading : .trailing)
                }
            }
            .foregroundStyle(.white)
            .clipShape(.rect(cornerRadius: 17))
            .contentShape(.rect(cornerRadius: 17))
        }
        .buttonStyle(.plain)
        .focused($focused)
        .overlay(alignment: .topLeading) {
            YunYuFavoriteButton(work: work, service: service, onImage: true, hovered: hovered || focused).padding(inset)
        }
        .onHover { hovered = $0 }
        .accessibilityLabel("查看壁纸，" + work.title + "，" + work.categoryName + "，" + work.mediaLabel)
    }
}

/// 专题入口的封面和作品数都按桌面可见范围展示。
struct YunYuTopicTile: View {
    let topic: YunYuGroup
    let service: YunYuCatalogService

    var body: some View {
        YunYuArtwork(url: topic.coverUrl, service: service)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.68)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                HStack {
                    Text(topic.name).font(.title3.bold()).lineLimit(1)
                    Spacer()
                    Text("\(topic.count) 张").font(.callout)
                }.foregroundStyle(.white).padding(16)
            }
            .clipShape(.rect(cornerRadius: 12))
    }
}

/// 自适应网格按作品标识复用缩略图，少量结果在大窗口中也保持常规卡片大小。
struct YunYuWorkGrid: View {
    @AppStorage("wallpaperGridColumns") private var preferredColumns = 0
    @Environment(\.browserPage) private var page
    let works: [YunYuWork]
    let service: YunYuCatalogService
    let width: CGFloat
    let open: (YunYuWork) -> Void

    var body: some View {
        let minimum = min(width, works.count == 2 && width >= 720 ? 344 : (width < 620 ? 192 : 240))
        let count = WallpaperGridMenu.count(width: width, spacing: 14, preferred: preferredColumns, automatic: max(1, minimum))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: count), spacing: 14) {
            ForEach(works) { work in
                YunYuWorkTile(work: work, service: service, open: open)
            }
        }
        .scrollTargetLayout()
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
    }

    /// 左右键沿当前筛选结果移动，不跳出当前专题。
    private func move(_ step: Int) -> KeyPress.Result {
        guard let page else { return .ignored }
        if let next = page.neighbor(works.map { "work:" + $0.id }, step: step) { page.move(to: next) }
        return .handled
    }
}
