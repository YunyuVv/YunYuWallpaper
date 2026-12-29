import SwiftData
import Foundation
import Observation

/// 顶部导航只切换图库内的浏览模式，专题详情隶属于专题页。
enum YunYuSection: String, CaseIterable {
    case home = "推荐", library = "全部壁纸", collections = "专题"
}

/// 画廊只持有轻量元数据。请求由视图任务驱动，切换条件、离开页面时自动取消。
@Observable
@MainActor
final class YunYuCatalogStore {
    /// 一次只加载一个分页方向，避免混用分类、专题目录和作品游标。
    private enum Action { case first, search, more, categories, refresh }

    private(set) var section: YunYuSection = .home
    private(set) var filter = YunYuFilter()
    private(set) var topic: YunYuGroup?
    private(set) var homepage: YunYuHome?
    private(set) var categories: [YunYuGroup] = []
    private(set) var collections: [YunYuGroup] = []
    private(set) var items: [YunYuWork] = []
    private(set) var cursor: String?
    private(set) var categoryCursor: String?
    private var collectionCursor: String?
    private(set) var loading = true
    private(set) var failure: String?
    private(set) var revision = 0
    private var action = Action.first
    private var categoriesChecked = Date.distantPast
    private var collectionsChecked = Date.distantPast

    var canLoadMore: Bool {
        if section == .collections && topic == nil { return collectionCursor != nil }
        return section != .home && cursor != nil
    }

    /// 切换入口恢复未筛选列表，返回专题目录时保留已追加的专题。
    func show(_ next: YunYuSection, topic: YunYuGroup? = nil) {
        section = next
        self.topic = topic
        filter = .init()
        request(.first)
    }

    /// 从任意入口搜索时转到作品列表，已选分类和排序继续生效。
    func search(_ value: String) {
        guard filter.keyword != value else { return }
        section = .library
        topic = nil
        filter.keyword = value
        request(.search)
    }

    /// 分类变化后必须从第一页重新查询。
    func selectCategory(_ id: String?) {
        guard filter.category != id else { return }
        filter.category = id
        request(.first)
    }

    /// 时间方向变化后不沿用之前的游标。
    func sort(_ order: YunYuOrder) {
        guard filter.order != order else { return }
        filter.order = order
        request(.first)
    }

    /// 手动刷新保留当前条件。
    func refresh() { request(.refresh) }

    /// 失败重试保留最后一次分页方向。
    func retry() { request(action) }

    /// 追加当前专题目录或当前作品列表。
    func more() {
        if !loading && canLoadMore { request(.more) }
    }

    /// 追加分类时不改动正在浏览的作品和游标。
    func moreCategories() {
        if !loading && categoryCursor != nil { request(.categories) }
    }

    /// 只在切换浏览条件时清空作品。刷新和翻页失败仍能浏览已有内容。
    private func request(_ next: Action) {
        if next == .first || next == .search {
            items = []
            cursor = nil
        }
        action = next
        failure = nil
        loading = true
        revision += 1
    }

    /// 每次等待后同时检查任务取消和请求序号，旧响应不能覆盖新条件。
    func load(_ service: YunYuCatalogService) async {
        let token = revision
        let operation = action
        guard loading else { return }
        defer { if revision == token && !Task.isCancelled { loading = false } }
        do {
            if operation == .search && !filter.term.isEmpty {
                try await Task.sleep(for: .milliseconds(300))
                try validate(token)
            }
            if filter.term.utf16.count > 80 {
                failure = "搜索词过长，请缩短后重试"
                return
            }
            if operation == .categories {
                let next = try await service.directory(.categories, cursor: categoryCursor)
                try validate(token)
                categories = merged(categories, next.items)
                categoryCursor = next.nextCursor == categoryCursor ? nil : next.nextCursor
                return
            }
            let refresh = operation == .refresh
            let append = operation == .more
            switch section {
            case .home:
                let page = try await service.home(refresh: refresh) { [weak self] cached in
                    guard let self, self.revision == token, !Task.isCancelled else { return }
                    self.installHome(cached, stale: true)
                }
                try validate(token)
                installHome(page)
            case .collections where topic == nil:
                if append || refresh || Date().timeIntervalSince(collectionsChecked) >= 1800 {
                    let previous = append ? collectionCursor : nil
                    let base = append ? collections : []
                    let page = try await service.directory(.collections, cursor: previous, refresh: refresh) { [weak self] cached in
                        guard let self, self.revision == token, !Task.isCancelled else { return }
                        self.collections = self.merged(base, cached.items)
                    }
                    try validate(token)
                    collections = merged(base, page.items)
                    collectionCursor = page.nextCursor == previous ? nil : page.nextCursor
                    if !append { collectionsChecked = Date() }
                }
            case .library, .collections:
                if section == .library && refresh {
                    try await reloadCategories(service, token: token, refresh: true)
                }
                let previous = append ? cursor : nil
                let base = append ? items : []
                let page: YunYuPage
                if let topic {
                    let result = try await service.collection(id: topic.id, cursor: previous, refresh: refresh) { [weak self] cached in
                        guard let self, self.revision == token, !Task.isCancelled, cached.collection.id == topic.id else { return }
                        self.items = self.merged(base, cached.items)
                    }
                    try validate(token)
                    self.topic = result.collection
                    page = YunYuPage(items: result.items, nextCursor: result.nextCursor)
                } else {
                    page = try await service.list(cursor: previous, filter: filter, refresh: refresh) { [weak self] cached in
                        guard let self, self.revision == token, !Task.isCancelled else { return }
                        self.items = self.merged(base, cached.items)
                    }
                    try validate(token)
                }
                items = merged(base, page.items)
                cursor = page.nextCursor == previous ? nil : page.nextCursor
                if section == .library && !refresh && Date().timeIntervalSince(categoriesChecked) >= 1800 {
                    try await reloadCategories(service, token: token, refresh: false)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled, revision == token else { return }
            if case YunYuError.withdrawn = error, topic != nil {
                items = []
                cursor = nil
                failure = "专题已下线或暂无可用壁纸"
            } else {
                failure = "无法加载云屿图库"
            }
            LogCenter.log("[云屿图库] 浏览请求失败", level: .warning)
        }
    }

    /// 常规浏览先显示作品，避免分类目录断网时挡住已缓存的作品。手动刷新先核对选中分类。
    private func reloadCategories(_ service: YunYuCatalogService, token: Int, refresh: Bool) async throws {
        let page = try await service.directory(.categories, refresh: refresh) { [weak self] cached in
            guard let self, self.revision == token, !Task.isCancelled else { return }
            self.categories = cached.items
        }
        try validate(token)
        let selected = categories.first { $0.id == filter.category }
        categories = page.items
        categoryCursor = page.nextCursor
        categoriesChecked = Date()
        if refresh, let selected, !categories.contains(where: { $0.id == selected.id }) {
            // 选中的是后续页里的分类时保留入口，直到目录可以确定它已消失。
            if categoryCursor == nil { filter.category = nil }
            else { categories.append(selected) }
        }
    }

    /// 首页自带两个目录的首屏，过期时先渲染它们，但不延长旧目录的有效期。
    private func installHome(_ page: YunYuHome, stale: Bool = false) {
        homepage = page
        categories = page.categories.items
        categoryCursor = page.categories.nextCursor
        collections = page.collections.items
        collectionCursor = page.collections.nextCursor
        categoriesChecked = stale ? .distantPast : Date()
        collectionsChecked = categoriesChecked
    }

    /// 页面重新发起请求时，服务端的旧游标响应即使成功也应丢弃。
    private func validate(_ token: Int) throws {
        try Task.checkCancellation()
        if token != revision { throw CancellationError() }
    }

    /// 翻页期间内容可能被重新编排，按公开标识去重并保留顺序。
    private func merged<T: Identifiable>(_ current: [T], _ next: [T]) -> [T] {
        var ids = Set(current.map(\.id))
        return current + next.filter { ids.insert($0.id).inserted }
    }
}

extension MediaImportService {
    /// 按文件大小预筛选，限制在当前版本的摘要目录内。实际复用时还需比对完整路径。
    private static func yunYuRecords(_ asset: YunYuAsset, context: ModelContext) throws -> [MediaItem] {
        let size = asset.sizeBytes
        let query = FetchDescriptor<MediaItem>(predicate: #Predicate { $0.sizeBytes == size })
        return try context.fetch(query).filter { item in
            let folder = item.fileURL.deletingLastPathComponent()
            return folder.lastPathComponent == asset.sha256 &&
                folder.deletingLastPathComponent().lastPathComponent == "YunYu" &&
                item.fileURL.pathExtension == asset.fileExtension
        }
    }

    /// 只认已登记且仍能通过完整性校验的本机成品，作品改名不影响状态。
    static func hasYunYu(_ asset: YunYuAsset, service: YunYuCatalogService, context: ModelContext) async throws -> Bool {
        for record in try yunYuRecords(asset, context: context) {
            if try await service.isValidCopy(record.fileURL, asset: asset) { return true }
        }
        return false
    }

    /// 已校验文件位于素材库内，使用同一容器登记元数据，不再复制大文件或跨线程传递 SwiftData 对象。
    static func importYunYu(_ asset: YunYuAsset, title: String, category: String, service: YunYuCatalogService,
                            context: ModelContext, directory: URL? = nil, workID: String? = nil,
                            progress: (@Sendable (Int) -> Void)? = nil) async throws -> MediaItem {
        let root = try directory ?? appMediaDirectory()
        let file = try await service.download(asset, title: title, directory: root, workID: workID, progress: progress)
        try Task.checkCancellation()
        // SwiftData 对 URL 的存储表示可能不同，先按大小缩小范围，再核对摘要目录内的标准路径。
        let path = file.resolvingSymlinksInPath().standardizedFileURL.path
        if let existing = try yunYuRecords(asset, context: context).first(where: {
            $0.fileURL.resolvingSymlinksInPath().standardizedFileURL.path == path
        }) { return existing }
        let item = MediaItem(type: asset.isVideo ? .video : .image, fileURL: file, width: Double(asset.width),
                             height: Double(asset.height), duration: asset.durationMs.map { Double($0) / 1000 },
                             frameRate: asset.frameRate.map(Double.init), sizeBytes: asset.sizeBytes,
                             tags: "云屿图库," + category + "," + title)
        context.insert(item)
        do {
            try context.save()
            if directory == nil { LogCenter.log("[云屿图库] 已加入我的壁纸") }
            return item
        } catch {
            context.delete(item)
            throw error
        }
    }
}
