import SwiftUI
import SwiftData

/// iPhone 与 iPad 使用独立于桌面客户端的 SwiftData 容器。
@main
struct YunYuWallpaperApp: App {
    var body: some Scene {
        WindowGroup {
            GalleryRoot()
                .tint(.indigo)
        }
        .modelContainer(for: YunYuFavorite.self)
    }
}

/// 仅切换显示区域，收藏不改变已加载的在线浏览位置。
enum GalleryArea: String, CaseIterable, Identifiable {
    case home = "推荐", library = "全部壁纸", collections = "专题", favorites = "收藏"

    var id: Self { self }
    var icon: String {
        switch self {
        case .home: "sparkles"
        case .library: "square.grid.2x2"
        case .collections: "rectangle.stack"
        case .favorites: "heart"
        }
    }
    var section: YunYuSection? {
        switch self {
        case .home: .home
        case .library: .library
        case .collections: .collections
        case .favorites: nil
        }
    }
}

/// 资源目标取决于设备类型，iPad 窄窗口仍然使用平板成品。
extension YunYuTarget {
    var label: String {
        switch self {
        case .phone: "手机"
        case .tablet: "平板"
        case .desktop: "桌面"
        }
    }
    var icon: String {
        switch self {
        case .phone: "iphone"
        case .tablet: "ipad"
        case .desktop: "desktopcomputer"
        }
    }
}

extension YunYuCatalogService {
    /// 同一作品在多端可能有不同的裁切版本，移动端按服务和规格分别收藏。
    nonisolated var favoriteSource: String { source + "|" + target.rawValue }
}

/// 固定详情页的数据源与访问顺序，取消收藏不打断翻页。
@MainActor @Observable
final class GallerySelection: Identifiable {
    let service: YunYuCatalogService
    var preview: YunYuPreview

    /// 保留点击瞬间的列表快照，不把后续翻页结果插入已打开的预览。
    init(_ work: YunYuWork, items: [YunYuWork], service: YunYuCatalogService) {
        self.service = service
        preview = YunYuPreview(work, in: items)
    }
}

/// 一个窗口只保留当前设备与桌面两个会话。切换设备时重置分页，收藏仍可回到原始规格。
@MainActor @Observable
final class MobileGallery {
    let native: YunYuCatalogService
    let desktop: YunYuCatalogService
    private(set) var service: YunYuCatalogService
    private(set) var browser = YunYuCatalogStore()
    private(set) var area = GalleryArea.home
    var selection: GallerySelection?
    var favoriteError = false

    /// 显式传入设备与服务地址，便于隔离单元测试和真机调试。
    init(target: YunYuTarget = UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone,
         base: URL = YunYuCatalogConfiguration.initialURL) {
        let local = YunYuCatalogService(base: base, target: target)
        native = local
        service = local
        desktop = YunYuCatalogService(base: base, target: .desktop)
    }

    /// 切换资源类型不继承另一个设备的搜索、分类或游标。
    func choose(_ next: YunYuCatalogService) {
        guard service !== next else { return }
        service = next
        browser = YunYuCatalogStore()
        area = .home
    }

    /// 从收藏返回时复用原页面的已加载作品和筛选条件。
    func show(_ next: GalleryArea) {
        guard next != area else { return }
        area = next
        if let section = next.section, browser.section != section {
            browser.show(section)
        }
    }

    /// 从推荐页进入分类时一次切换到列表，查询由根视图统一驱动。
    func browse(category: String?) {
        show(.library)
        browser.selectCategory(category)
    }

    /// 精选、列表和收藏共用同一个全屏预览入口。
    func open(_ item: YunYuWork, in works: [YunYuWork], via source: YunYuCatalogService) {
        selection = GallerySelection(item, items: works, service: source)
    }

    /// 失败回滚独立的收藏上下文，避免下一次保存意外提交上次失败的变更。
    func toggle(_ work: YunYuWork, via source: YunYuCatalogService, context: ModelContext) {
        do {
            try YunYuFavorite.toggle(work, source: source.favoriteSource, context: context)
        } catch {
            context.rollback()
            favoriteError = true
        }
    }
}
