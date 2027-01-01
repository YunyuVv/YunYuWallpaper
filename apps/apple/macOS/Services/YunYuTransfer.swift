import Foundation
import Observation
import SwiftData

/// 只管理当前详情中一个版本的导入。关闭、切换版本或取消后，旧任务不能更新界面或设置桌面。
@MainActor
@Observable
final class YunYuTransfer {
    /// 区分仅加入素材库与导入后应用，失败重试保留用户的原始意图。
    enum Intent { case save, apply }

    /// 即使连续重试同一个动作也使用独立编号，避免迟到的回调进入下一次下载。
    struct Request: Equatable {
        let id = UUID()
        let intent: Intent
    }

    private(set) var request: Request?
    private(set) var percent = 0
    private(set) var localFile: URL?
    var imported: Bool { localFile != nil }
    private(set) var failure: String?
    private(set) var retryIntent: Intent?
    private var inspectionID: UUID?
    var inspecting: Bool { inspectionID != nil }

    /// 浏览详情只查本机记录，不触发成品下载。开始下载后忽略之前的查询结果。
    func inspect(_ asset: YunYuAsset, service: YunYuCatalogService, context: ModelContext) async {
        guard request == nil else { return }
        let token = UUID()
        inspectionID = token
        defer { if inspectionID == token { inspectionID = nil } }
        do {
            let file = try await MediaImportService.localYunYu(asset, service: service, context: context)
            if !Task.isCancelled && inspectionID == token { localFile = file }
        } catch {
            guard !Task.isCancelled, inspectionID == token else { return }
            failure = YunYuError.message(for: error)
            LogCenter.log("[云屿图库] 本地版本检查失败", level: .warning)
        }
    }

    /// 交给 SwiftUI 的视图任务执行，重复点击不会产生并行下载。
    func start(_ intent: Intent) {
        guard request == nil else { return }
        inspectionID = nil
        percent = 0
        failure = nil
        retryIntent = nil
        request = Request(intent: intent)
    }

    /// 立即撤销应用意图，视图的任务标识变化会继续取消底层网络操作。
    func cancel() { request = nil }

    /// 文件校验与 SwiftData 保存全部成功后才允许通知主窗口。测试可传入临时目录和替代回调。
    func run(_ job: Request, asset: YunYuAsset, work: YunYuWork, service: YunYuCatalogService,
             context: ModelContext, directory: URL? = nil, onApply: (MediaItem) -> Void) async {
        guard request == job, !Task.isCancelled else { return }
        defer { if request == job { request = nil } }
        do {
            let item = try await MediaImportService.importYunYu(asset, title: work.title, category: work.categoryName,
                service: service, context: context, directory: directory, work: work) { [weak self] value in
                    Task { @MainActor in
                        guard let self, self.request == job, value > self.percent else { return }
                        self.percent = value
                    }
                }
            guard request == job, !Task.isCancelled else { return }
            localFile = item.fileURL
            if job.intent == .apply { onApply(item) }
        } catch {
            guard request == job, !Task.isCancelled else { return }
            localFile = nil
            failure = YunYuError.message(for: error)
            retryIntent = job.intent
            LogCenter.log("[云屿图库] 下载或导入失败", level: .error)
        }
    }
}
