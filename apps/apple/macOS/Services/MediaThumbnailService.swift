import Foundation
import AVFoundation
import ImageIO
import CoreGraphics

// MediaThumbnailService：串行生成静态缩略图，合并相同请求，浏览视频时不创建播放器。
actor MediaThumbnailService {
    static let shared = MediaThumbnailService()

    // Pending：共享生成任务及其使用者，最后一个界面取消后停止取帧或排队工作。
    private struct Pending {
        let task: Task<CGImage, Error>
        var consumers: Set<UUID>
    }

    private var pending: [MediaThumbnailRequest: Pending] = [:]
    private var generators: [MediaThumbnailRequest: AVAssetImageGenerator] = [:]
    private var tail: Task<Void, Never>?

    // image：同源请求共用任务，单个界面取消不会影响仍需该封面的其他界面。
    func image(for request: MediaThumbnailRequest) async throws -> CGImage {
        try Task.checkCancellation()
        let consumer = UUID()
        let task: Task<CGImage, Error>
        if var existing = pending[request] {
            existing.consumers.insert(consumer)
            pending[request] = existing
            task = existing.task
        } else {
            let previous = tail
            task = Task {
                await previous?.value
                try Task.checkCancellation()
                return try await generate(request)
            }
            pending[request] = Pending(task: task, consumers: [consumer])
            tail = Task { _ = await task.result }
        }
        defer { release(request, consumer: consumer) }
        return try await withTaskCancellationHandler {
            let image = try await task.value
            try Task.checkCancellation()
            return image
        } onCancel: {
            Task { await self.release(request, consumer: consumer) }
        }
    }

    // cancelAll：清理缓存时取消尚未完成的生成，避免旧任务重新填充缓存。
    func cancelAll() {
        for request in pending.keys {
            pending[request]?.task.cancel()
            generators[request]?.cancelAllCGImageGeneration()
        }
        pending.removeAll()
    }

    // release：取消最后一个使用者的任务，生成器在所属 actor 内停止，避免 Sendable 违规。
    private func release(_ request: MediaThumbnailRequest, consumer: UUID) {
        guard var entry = pending[request], entry.consumers.remove(consumer) != nil else { return }
        if entry.consumers.isEmpty {
            entry.task.cancel()
            generators[request]?.cancelAllCGImageGeneration()
            pending.removeValue(forKey: request)
        } else { pending[request] = entry }
    }

    // generate：图片按原比例缩采样，视频只提取一帧，限制中间图片尺寸。
    private func generate(_ request: MediaThumbnailRequest) async throws -> CGImage {
        let limit = max(1, min(request.maximumPixelSize, request.featured ? 2560 : 1024))
        if !request.isVideo {
            return try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(request.url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: limit
                      ] as CFDictionary) else {
                    throw NSError(domain: "MediaThumbnailService", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取图片缩略图"])
                }
                try Task.checkCancellation()
                return image
            }
        }
        let asset = AVURLAsset(url: request.url)
        let duration = try await asset.load(.duration).seconds
        try Task.checkCancellation()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: limit, height: limit)
        generators[request] = generator
        defer { if generators[request] === generator { generators.removeValue(forKey: request) } }
        let seconds = duration.isFinite && duration > 0 ? min(0.25, duration / 10) : 0
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        // 生成器只留在此 actor；用非弃用的回调 API 桥接，取消时不跨 actor 传递非 Sendable 对象。
        let image = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
            generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { _, image, _, result, error in
                switch result {
                case .succeeded:
                    if let image { continuation.resume(returning: image) }
                    else { continuation.resume(throwing: CocoaError(.fileReadCorruptFile)) }
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .failed: continuation.resume(throwing: error ?? CocoaError(.fileReadCorruptFile))
                @unknown default: continuation.resume(throwing: CocoaError(.fileReadUnknown))
                }
            }
        }
        try Task.checkCancellation()
        return image
    }
}

/// 由当前主图提取一个侧栏色及标题位置，不保留位图，也不在网格内重复采样。
nonisolated struct FeaturedComposition: Equatable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let titleOnLeft: Bool
}

extension MediaThumbnailService {
    /// 仅对已经解码的主图做一次低分辨率采样，比较底部两侧的亮度变化，给细节更多的一侧留白。
    func composition(of image: CGImage) -> FeaturedComposition? {
        let width = 48, height = 28
        guard let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        bitmap.interpolationQuality = .medium
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var red = 0, green = 0, blue = 0, left = 0, right = 0
        for row in 0..<height {
            var last = 0
            for column in 0..<width {
                let offset = (row * width + column) * 4
                let r = Int(bytes[offset]), g = Int(bytes[offset + 1]), b = Int(bytes[offset + 2])
                red += r
                green += g
                blue += b
                let brightness = (r * 3 + g * 6 + b) / 10
                // 标题和按钮集中在画面下四分之一，明亮区域会降低白字对比度。
                if row >= 20 && row < 27 && column > 0 {
                    let score = abs(brightness - last) * 2 + brightness
                    if column < 15 { left += score }
                    if column >= 34 { right += score }
                }
                last = brightness
            }
        }
        let divisor = Double(width * height * 255)
        return FeaturedComposition(red: Double(red) / divisor, green: Double(green) / divisor,
                                   blue: Double(blue) / divisor, titleOnLeft: left < right)
    }
}
