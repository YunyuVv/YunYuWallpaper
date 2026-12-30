import SwiftUI

// MediaThumbnailView：异步显示图片或视频静态封面，离开可见区域时释放视图持有的图片。
struct MediaThumbnailView: View {
    let item: MediaItem
    var maximumPixelSize = 800
    var onComposition: ((FeaturedComposition) -> Void)?
    private var featured: Bool { onComposition != nil }
    @State private var image: NSImage?
    @State private var failureReason: String?

    private var taskID: String {
        "\(item.id)|\(item.fileURL.path)|\(item.typeRaw)|\(item.sizeBytes ?? 0)|\(item.bookmarkData?.hashValue ?? 0)|\(maximumPixelSize)"
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(nsColor: .controlBackgroundColor)
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: item.type == .video ? "film" : "photo")
                            .font(.title3).foregroundStyle(.secondary)
                        if failureReason != nil && geometry.size.width > 100 {
                            Text(item.fileURL.lastPathComponent).font(.caption2).lineLimit(1)
                                .foregroundStyle(.secondary).padding(.horizontal, 8)
                        }
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .help(failureReason ?? item.fileURL.lastPathComponent)
        .task(id: taskID) { await load() }
        .onDisappear { image = nil }
    }

    // load：复用安全访问与有界内存缓存，完成前校验取消状态，不把模型传到后台。
    private func load() async {
        // 主图由素材 ID 隔离，调整窗口时旧尺寸留到新图就绪，避免拖动时反复闪烁。
        if !featured { image = nil }
        failureReason = nil
        do {
            try Task.checkCancellation()
            let token = try MediaAccessService.beginAccess(for: item)
            defer { token.stopAccess() }
            let values = try token.url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let key = "poster-v1|\(token.url.standardizedFileURL.path)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values.fileSize ?? 0)|\(item.typeRaw)|\(maximumPixelSize)"
            if !featured, let cached = ThumbnailCache.shared.image(forKey: key) { image = cached; return }
            if featured && image != nil { try await Task.sleep(for: .milliseconds(140)) }
            let revision = ThumbnailCache.shared.revision
            let request = MediaThumbnailRequest(url: token.url, isVideo: item.type == .video, maximumPixelSize: maximumPixelSize, cacheKey: key, featured: featured)
            let result = try await MediaThumbnailService.shared.image(for: request)
            try Task.checkCancellation()
            if let onComposition, let composition = await MediaThumbnailService.shared.composition(of: result) {
                try Task.checkCancellation()
                onComposition(composition)
            }
            let bitmap = NSBitmapImageRep(cgImage: result)
            let loaded = NSImage(size: bitmap.size)
            loaded.addRepresentation(bitmap)
            image = loaded
            if !featured && ThumbnailCache.shared.revision == revision { ThumbnailCache.shared.setImage(loaded, forKey: key) }
        } catch is CancellationError { }
        catch {
            if Task.isCancelled { return }
            failureReason = "无法预览：\(error.localizedDescription)"
            LogCenter.log("[缩略图] \(item.fileURL.lastPathComponent)：\(error.localizedDescription)", level: .warning)
        }
    }
}
