import Foundation // 基础能力
import Observation // @Observable
import SwiftData // SwiftData

// PexelsWallpaperStore：Pexels 状态和业务逻辑
@MainActor
@Observable
final class PexelsWallpaperStore { // 状态类
    var items: [PexelsMediaItem] = [] // 列表数据
    var query: String = "wallpaper" // 搜索关键词（显式默认值）
    var filter: PexelsMediaFilter = .all // 类型筛选
    var orientation: PexelsOrientation = .landscape // 方向筛选（默认横图）
    var perPage: Int = 12 // 每页数量
    var page: Int = 1 // 当前页
    var prefer4K: Bool = true // 4K 优先
    var isLoading: Bool = false // 加载状态
    var errorMessage: String? // 错误信息
    var downloadingIDs: Set<String> = [] // 下载中的 ID
    var downloadProgressByID: [String: Double] = [:] // 下载进度（0...1）
    var lastUpdated: Date? // 最近更新时间
    private let defaults: UserDefaults
    var apiKey: String {
        didSet { // 变化时持久化
            defaults.set(apiKey, forKey: "pexelsAPIKey")
        }
    }

    // init：正式应用沿用原密钥偏好，离屏检查使用独立的临时偏好域。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        apiKey = defaults.string(forKey: "pexelsAPIKey") ?? ""
    }

    // load：加载当前页数据
    func load() async { // 拉取方法
        if isLoading { return } // 防止重复请求
        isLoading = true // 开始加载
        errorMessage = nil // 清空错误
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines) // 规范化输入
        guard !trimmedQuery.isEmpty else { // 关键词为空直接拦截
            isLoading = false // 结束加载
            errorMessage = "请输入搜索关键词" // 错误提示
            LogCenter.log("[Pexels] 拉取终止：搜索关键词为空", level: .warning) // 日志
            return
        }
        LogCenter.log("[Pexels] 开始拉取：query=\(trimmedQuery) type=\(filter.rawValue) page=\(page) per=\(perPage) orientation=\(orientation.rawValue)", level: .debug) // 日志
        do {
            items = try await PexelsWallpaperService.fetchMedia( // 拉取数据
                apiKey: apiKey, // Key
                query: trimmedQuery, // 搜索词
                page: page, // 页码
                perPage: perPage, // 每页
                filter: filter, // 类型
                orientation: orientation, // 方向
                prefer4K: prefer4K // 4K 优先
            )
            lastUpdated = Date() // 更新时间
            LogCenter.log("[Pexels] 拉取成功：\(items.count) 条", level: .debug) // 成功日志
        } catch {
            errorMessage = error.localizedDescription // 展示错误
            LogCenter.log("[Pexels] 拉取失败：\(error.localizedDescription)", level: .error) // 错误日志
        }
        isLoading = false // 结束加载
    }

    // resetAndLoad：重置分页并拉取
    func resetAndLoad() async { // 重置
        page = 1 // 回到第一页
        await load() // 拉取
    }

    // nextPage：下一页
    func nextPage() async { // 翻页
        page += 1 // 自增
        await load() // 拉取
    }

    // prevPage：上一页
    func prevPage() async { // 翻页
        guard page > 1 else { return } // 第一页不可减
        page -= 1 // 自减
        await load() // 拉取
    }

    // downloadToLibrary：下载到素材库
    func downloadToLibrary(_ item: PexelsMediaItem, modelContext: ModelContext) async { // 下载方法
        if downloadingIDs.contains(item.id) { return } // 防止重复下载
        downloadingIDs.insert(item.id) // 标记下载中
        downloadProgressByID[item.id] = 0 // 初始进度
        var lastLoggedPercent = -1 // 上次日志进度
        defer {
            downloadingIDs.remove(item.id) // 结束移除
            downloadProgressByID[item.id] = nil // 清理进度
        }

        LogCenter.log("[Pexels] 开始下载：\(item.title) | \(item.kind.displayName)") // 日志
        do {
            let tempURL: URL // 临时文件
            switch item.kind { // 按类型下载
            case .image:
                let ext = item.downloadURL.pathExtension.isEmpty ? "jpg" : item.downloadURL.pathExtension.lowercased() // 扩展名
                tempURL = try await PexelsWallpaperService.downloadToTempFile( // 流式下载到临时文件
                    from: item.downloadURL,
                    apiKey: apiKey,
                    fileName: "pexels_\(item.sourceID).\(ext)"
                ) { [self] progress in
                    self.downloadProgressByID[item.id] = progress // 更新进度
                    let percent = Int(progress * 100) // 百分比
                    if percent >= lastLoggedPercent + 10 || percent == 100 { // 每 10% 打点
                        lastLoggedPercent = percent // 记录
                        LogCenter.log("[Pexels] 下载进度：\(item.title) \(percent)%") // 日志
                    }
                }
            case .video:
                let ext = item.downloadURL.pathExtension.isEmpty ? "mp4" : item.downloadURL.pathExtension.lowercased() // 扩展名
                tempURL = try await PexelsWallpaperService.downloadToTempFile( // 流式下载到临时文件
                    from: item.downloadURL,
                    apiKey: apiKey,
                    fileName: "pexels_\(item.sourceID).\(ext)"
                ) { [self] progress in
                    self.downloadProgressByID[item.id] = progress // 更新进度
                    let percent = Int(progress * 100) // 百分比
                    if percent >= lastLoggedPercent + 10 || percent == 100 { // 每 10% 打点
                        lastLoggedPercent = percent // 记录
                        LogCenter.log("[Pexels] 下载进度：\(item.title) \(percent)%") // 日志
                    }
                }
            }

            let importResult = try await MediaImportService.importMedia(from: tempURL) // 等待导入完成后再保存和清理临时文件
            modelContext.insert(importResult.item) // 插入数据库
            try? modelContext.save() // 保存
            try? FileManager.default.removeItem(at: tempURL) // 清理临时文件
            LogCenter.log("[Pexels] 下载并导入成功：\(item.title)") // 成功日志
        } catch {
            LogCenter.log("[Pexels] 下载失败：\(error.localizedDescription)", level: .error) // 失败日志
        }
    }
}
