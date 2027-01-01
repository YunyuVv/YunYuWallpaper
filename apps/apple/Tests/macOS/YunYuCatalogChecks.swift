import Foundation
import SwiftData
@testable import wallpaper

/// 用临时目录和内存模型验证公开图库，不写入正式偏好、素材库或桌面。
enum YunYuCatalogChecks {
    /// 在独立偏好域验证默认地址、输入校验、重启读取和恢复默认，不访问测试域名。
    static func configuration(_ configuration: YunYuCatalogConfiguration, defaults: UserDefaults) throws {
        let production = YunYuCatalogConfiguration.production
        precondition(configuration.service.source == production.absoluteString)
        let initial = configuration.service
        for invalid in ["", "http://example.com", "https://name:pass@example.com", "example.com/admin",
                        "example.com/api/v1", "example.com?q=1", "example.com#test", "example.com:65536", "invalid address"] {
            do {
                try configuration.save(invalid)
                preconditionFailure("不应接受无效的根地址")
            } catch YunYuError.invalidAddress {}
        }
        precondition(configuration.service === initial)
        try configuration.save("  Gallery.Example.com:443/ ")
        precondition(configuration.service.source == "https://gallery.example.com" && configuration.service !== initial)
        let saved = configuration.service
        try configuration.save("https://gallery.example.com")
        precondition(configuration.service === saved)
        let reopened = YunYuCatalogConfiguration(defaults: defaults)
        precondition(reopened.service.source == saved.source)
        try configuration.save("http://localhost:16666")
        precondition(configuration.service.source == "http://localhost:16666")
        try configuration.save(production.absoluteString)
        precondition(YunYuCatalogConfiguration(defaults: defaults).service.source == production.absoluteString)
        print("图库地址校验、切换、重新打开与恢复默认通过")
    }

    /// 每次画廊检查都验证协议解码、资源选择和地址范围，不依赖外部服务。
    static func offline() throws {
        precondition(YunYuCatalogService.endpoint("http://localhost:16666") != nil)
        precondition(YunYuCatalogService.endpoint("http://remote.example") == nil)
        precondition(YunYuCatalogService.endpoint("https://user@example.test") == nil)
        precondition(YunYuCatalogService.endpoint("file:///tmp") == nil)
        let json = """
        {"id":"hill","title":"青丘","assets":[
          {"role":"video_cover","variant":"m","url":"https://example.test/c.jpg","width":640,"height":360,
           "size_bytes":10,"sha256":"a","mime_type":"image/jpeg"},
          {"role":"video","variant":"v","url":"https://example.test/v.mp4","width":1920,"height":1080,
           "size_bytes":20,"sha256":"b","mime_type":"video/mp4","frame_rate":24,"duration_ms":1500}
        ]}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let detail = try decoder.decode(YunYuDetail.self, from: Data(json.utf8))
        precondition(detail.versions.count == 1 && detail.versions.first?.fileExtension == "mp4")
        precondition(detail.versions.first?.durationMs == 1500)
        precondition(detail.recommendedVersion(screens: [], fitMode: .fill)?.isVideo == true)
        let image = YunYuAsset(role: "image", variant: "s", url: URL(filePath: "/unused"),
                               mimeType: "image/jpeg", width: 1920, height: 1080, sizeBytes: 10,
                               sha256: "sample", durationMs: nil, frameRate: nil)
        let both = YunYuDetail(id: "both", title: "双版本", attribution: nil, description: nil, assets: detail.assets + [image])
        precondition(both.recommendedVersion(screens: [], fitMode: .fill)?.id == image.id)
        precondition(both.recommendedVersion(screens: [], fitMode: .fill, preferVideo: true)?.isVideo == true)
        // 首页双版本按图片设置。若详情已撤掉图片，不能将这次点击解释为同意下载视频。
        let dual = YunYuWork(id: both.id, title: both.title, categoryName: "自然",
                             thumbnailUrl: image.url, hasImage: true, hasVideo: true)
        let direct = DiscoveryDownload(work: dual, target: YunYuDisplayTarget())
        let recommended = try direct.version(in: both)
        precondition(recommended.id == image.id)
        let changed = YunYuDetail(id: both.id, title: both.title, attribution: nil, description: nil, assets: detail.assets)
        do {
            _ = try direct.version(in: changed)
            preconditionFailure("版本发生变化时必须停止设置")
        } catch YunYuError.withdrawn {}
        checkResolution()
        checkPreview()
        precondition(YunYuError.message(for: URLError(.networkConnectionLost)) == "网络连接中断，请重试")
        precondition(YunYuError.message(for: URLError(.timedOut)) == "请求超时，请重试")
        precondition(YunYuError.message(for: YunYuError.withdrawn) == YunYuError.withdrawn.localizedDescription)
    }

    /// 验证精选与最新去重、首尾循环、方向预热、传输锁定和单图降级。
    private static func checkPreview() {
        let works = ["hill", "sea", "sky"].map { name in
            YunYuWork(id: name, title: name, categoryName: "自然",
                      thumbnailUrl: URL(string: "https://example.test/" + name)!, hasImage: true, hasVideo: false)
        }
        var preview = YunYuPreview(works[1], in: [works[0], works[1]] + works)
        precondition(preview.works.count == 3 && preview.index == 1 && preview.neighbor?.id == "sky")
        preview.move(-1, busy: true)
        precondition(preview.index == 1)
        preview.move(-1, busy: false)
        precondition(preview.current.id == "hill" && preview.neighbor?.id == "sky")
        preview.move(-1, busy: false)
        precondition(preview.current.id == "sky" && preview.neighbor?.id == "sea")
        preview.move(1, busy: false)
        precondition(preview.index == 0 && preview.neighbor?.id == "sea")
        var single = YunYuPreview(works[1], in: [])
        single.move(1, busy: false)
        precondition(single.current.id == "sea" && single.neighbor == nil)
    }

    /// 模拟常用桌面像素、多屏、超高分辨率和非 16:9 的适应与充满。
    private static func checkResolution() {
        let versions = [3840, 1920, 2560].map { width in
            YunYuAsset(role: "image", variant: String(width), url: URL(fileURLWithPath: "/unused"),
                mimeType: "image/jpeg", width: width, height: width * 9 / 16, sizeBytes: Int64(width),
                sha256: "example", durationMs: nil, frameRate: nil)
        }
        let detail = YunYuDetail(id: "test", title: "测试", attribution: nil, description: nil, assets: versions)
        let small = CGSize(width: 1920, height: 1080)
        let medium = CGSize(width: 2560, height: 1440)
        let tall = CGSize(width: 1920, height: 1200)
        precondition(detail.recommendedVersion(screens: [small], fitMode: .fill)?.width == 1920)
        precondition(detail.recommendedVersion(screens: [small, medium], fitMode: .fill)?.width == 2560)
        precondition(detail.recommendedVersion(screens: [tall], fitMode: .fit)?.width == 1920)
        precondition(detail.recommendedVersion(screens: [tall], fitMode: .fill)?.width == 2560)
        precondition(detail.recommendedVersion(screens: [CGSize(width: 5120, height: 2880)], fitMode: .fill)?.width == 3840)
        precondition(detail.recommendedVersion(screens: [], fitMode: .fill)?.width == 3840)
    }

    /// 仅在指定的本机或正式服务联调。默认只读列表，显式开启导入检查时最多下载一张图片和一条视频。
    static func check(service: YunYuCatalogService, directory: URL, context: ModelContext,
                      importFiles: Bool, snapshots: GallerySnapshots) async throws -> YunYuWork? {
        do {
            _ = try await service.detail(id: UUID().uuidString.lowercased())
            preconditionFailure("不存在的作品不应返回详情")
        } catch YunYuError.withdrawn {}
        let page = try await service.list(limit: 1)
        print("云屿图库首页检查通过，首条作品数 \(page.items.count)")
        guard let first = page.items.first else {
            if importFiles { throw YunYuError.withdrawn }
            return nil
        }
        if let cursor = page.nextCursor {
            let next = try await service.list(cursor: cursor, limit: 1)
            precondition(next.items.first?.id != first.id && !next.items.isEmpty)
            print("云屿图库游标翻页通过")
        }
        let thumb = try await service.artwork(first.thumbnailUrl, pixels: 640)
        precondition(max(thumb.width, thumb.height) <= 640)
        guard importFiles else { return first }
        let works = try await service.list().items
        for video in [false, true] {
            let candidates = works.filter { video ? $0.hasVideo : $0.hasImage }
            guard let work = candidates.first(where: { $0.title.contains("3840") }) ?? candidates.first else { continue }
            let detail = try await service.detail(id: work.id)
            let target = YunYuDisplayTarget()
            let direct = DiscoveryDownload(work: work, target: target)
            let recommended = try direct.version(in: detail)
            guard let asset = recommended.isVideo == video ? recommended : detail.versions.first(where: { $0.isVideo == video })
            else { throw YunYuError.invalidFile }
            let cancelled = Task {
                try await service.download(asset, title: work.title, directory: directory)
            }
            cancelled.cancel()
            do {
                _ = try await cancelled.value
                preconditionFailure("取消的下载不应完成")
            } catch is CancellationError {}
            catch let error as URLError where error.code == .cancelled {}
            let (progress, events) = AsyncStream<Int>.makeStream()
            let item = try await MediaImportService.importYunYu(asset, title: work.title, category: work.categoryName,
                service: service, context: context, directory: directory) { value in events.yield(value) }
            events.finish()
            var values: [Int] = []
            for await value in progress { values.append(value) }
            print("下载进度回调次数", values.count, "最终百分比", values.last ?? -1)
            precondition(values.last == 100 && values == values.sorted() && values.count <= 100)
            if asset.id == recommended.id, target.screen != nil {
                var applied: [UUID] = []
                try await direct.run(service: service, context: context, target: target, directory: directory) {
                    applied.append($0.id)
                }
                precondition(applied == [item.id] && direct.transfer.failure == nil)
                print("发现页一键设置重新核验、复用成品和替代回调通过")
            }
            if !video {
                try await checkTransfer(asset: asset, work: work, item: item, service: service,
                                        directory: directory, context: context, snapshots: snapshots)
            }
            let repeated = try await MediaImportService.importYunYu(asset, title: "同内容改名", category: work.categoryName,
                service: service, context: context, directory: directory)
            precondition(item.id == repeated.id, "相同文件重复登记")
            precondition(item.fileURL.resolvingSymlinksInPath().path.hasPrefix(directory.resolvingSymlinksInPath().path + "/"),
                         "素材必须位于临时目录")
            precondition(item.type == (video ? .video : .image) && item.sizeBytes == asset.sizeBytes)
            precondition(item.tags.contains(work.title))
            print("云屿图库\(asset.role)取消、校验、导入与去重通过，\(asset.width) × \(asset.height)")
            // 仅破坏当前测试目录中的副本，复用缓存时必须拒绝摘要不匹配的文件。
            let handle = try FileHandle(forUpdating: item.fileURL)
            let byte = try handle.read(upToCount: 1)!.first!
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: Data([byte ^ 1]))
            try handle.close()
            do {
                _ = try await service.download(asset, title: work.title, directory: directory)
                preconditionFailure("不应接受损坏的文件")
            } catch YunYuError.invalidFile {}
            if !video {
                let broken = YunYuTransfer()
                await broken.inspect(asset, service: service, context: context)
                precondition(!broken.imported && broken.failure != nil)
            }
            context.delete(item)
            try context.save()
        }
        return first
    }
}

extension YunYuCatalogChecks {
    /// 使用同一份真实目录依次验证栏目切换、取消旧搜索、组合筛选和专题返回。
    static func discovery(service: YunYuCatalogService, snapshots: GallerySnapshots) async throws {
        let store = YunYuCatalogStore()
        await store.load(service)
        guard let home = store.homepage else { throw YunYuError.unavailable }
        let content = YunYuGalleryContent(store: store, service: service, onApply: { _ in })
        let first = home.latest.items.first
        let groups = try await service.directory(.categories, limit: 1)
        precondition(groups.items.first?.id == home.categories.items.first?.id)
        if let cursor = groups.nextCursor {
            let next = try await service.directory(.categories, cursor: cursor, limit: 1)
            precondition(next.items.first?.id != groups.items.first?.id)
        }
        store.show(.library)
        await store.load(service)
        precondition(store.failure == nil && store.items.first?.id == first?.id)
        try await snapshots.save(content, name: "yunyu-grid", width: 820, height: 480, dark: false)
        if let category = home.categories.items.first {
            store.selectCategory(category.id)
            store.sort(.oldest)
            await store.load(service)
            precondition(store.failure == nil && !store.items.isEmpty)
            let expected = try await service.list(filter: store.filter)
            precondition(expected.items.map(\.id) == store.items.map(\.id))
            store.selectCategory(nil)
        }
        if let first {
            store.search("旧条件")
            let oldRequest = Task { await store.load(service) }
            await Task.yield()
            store.search(first.id)
            await store.load(service)
            await oldRequest.value
            let expected = try await service.list(filter: store.filter)
            precondition(!store.items.isEmpty && store.items.map(\.id) == expected.items.map(\.id))
            try await snapshots.save(content, name: "yunyu-search", width: 420, height: 460, dark: true)
            store.search(" +%_! " + UUID().uuidString)
            await store.load(service)
            precondition(store.failure == nil && store.items.isEmpty && store.cursor == nil)
        }
        store.show(.collections)
        await store.load(service)
        precondition(store.filter == YunYuFilter())
        try await snapshots.save(content, name: "yunyu-topics", width: 760, height: 460, dark: false)
        if let topic = store.collections.first {
            store.show(.collections, topic: topic)
            await store.load(service)
            let page = try await service.collection(id: topic.id, limit: 1)
            precondition(store.items.first?.id == page.items.first?.id && !store.items.isEmpty)
            if let cursor = page.nextCursor {
                let second = try await service.collection(id: topic.id, cursor: cursor, limit: 1)
                precondition(!second.items.isEmpty && second.items.first?.id != page.items.first?.id)
            }
            try await snapshots.save(content, name: "yunyu-topic", width: 760, height: 480, dark: true)
            store.show(.collections)
            await store.load(service)
            precondition(store.topic == nil && store.collections.first?.id == topic.id)
        }
        print("云屿首页、分类、组合搜索、时间排序与专题检查通过，精选 \(home.featured.count) 件，专题 \(store.collections.count) 个")
    }
}

extension YunYuCatalogChecks {
    /// 用回调记录代替系统桌面，验证重复打开、只保存、取消、重试和一键应用。
    private static func checkTransfer(asset: YunYuAsset, work: YunYuWork, item: MediaItem,
                                      service: YunYuCatalogService, directory: URL, context: ModelContext,
                                      snapshots: GallerySnapshots) async throws {
        let state = YunYuTransfer()
        await state.inspect(asset, service: service, context: context)
        precondition(state.imported && state.failure == nil)
        let versions = try await service.detail(id: work.id).versions
        if let other = versions.first(where: { !$0.isVideo && $0.sha256 != asset.sha256 }) {
            let otherState = YunYuTransfer()
            await otherState.inspect(other, service: service, context: context)
            precondition(!otherState.imported, "其他分辨率不应显示已加入")
        }
        let detail = YunYuDetailView(selection: YunYuPreview(work, in: [work]), service: service, onApply: { _ in preconditionFailure() })
        try await snapshots.save(detail, name: "yunyu-imported", width: 695, height: 540, dark: false)
        var applied: [UUID] = []
        state.start(.save)
        await state.run(state.request!, asset: asset, work: work, service: service, context: context,
                        directory: directory) { applied.append($0.id) }
        precondition(state.imported && applied.isEmpty)
        // 刚排队就关闭详情，视图任务取消后不能继续应用桌面。
        state.start(.apply)
        let pending = state.request!
        let running = Task {
            await state.run(pending, asset: asset, work: work, service: service, context: context,
                            directory: directory) { applied.append($0.id) }
        }
        state.cancel()
        running.cancel()
        await running.value
        precondition(applied.isEmpty && state.request == nil)
        state.start(.apply)
        let stale = state.request!
        state.cancel()
        state.start(.apply)
        await state.run(stale, asset: asset, work: work, service: service, context: context,
                        directory: directory) { applied.append($0.id) }
        precondition(applied.isEmpty && state.request != nil)
        await state.run(state.request!, asset: asset, work: work, service: service, context: context,
                        directory: directory) { applied.append($0.id) }
        precondition(applied == [item.id] && state.request == nil)

        // 暂存测试文件以模拟库记录存在、磁盘文件丢失；用禁用协议触发下载失败后重试。
        let missing = YunYuTransfer()
        try FileManager.default.moveItem(at: item.fileURL, to: directory.appending(component: UUID().uuidString))
        await missing.inspect(asset, service: service, context: context)
        precondition(!missing.imported)
        let invalid = YunYuAsset(role: asset.role, variant: asset.variant, url: URL(fileURLWithPath: "/unused"),
            mimeType: asset.mimeType, width: asset.width, height: asset.height, sizeBytes: asset.sizeBytes,
            sha256: asset.sha256, durationMs: nil, frameRate: nil)
        missing.start(.apply)
        await missing.run(missing.request!, asset: invalid, work: work, service: service, context: context,
                          directory: directory) { applied.append($0.id) }
        precondition(missing.failure != nil && missing.retryIntent == .apply && applied == [item.id])
        missing.start(missing.retryIntent!)
        await missing.run(missing.request!, asset: asset, work: work, service: service, context: context,
                          directory: directory) { applied.append($0.id) }
        precondition(missing.imported && missing.failure == nil && applied == [item.id, item.id])
        print("云屿版本识别、仅保存、取消旧请求、失败重试和一键应用回调通过")
    }
}
