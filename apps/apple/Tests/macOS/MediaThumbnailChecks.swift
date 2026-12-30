import AppKit
import AVFoundation
import CoreVideo
import ImageIO
import UniformTypeIdentifiers

// MediaThumbnailChecks：用临时图片和短视频验证原比例封面、缓存额度和任务取消。
@main
struct MediaThumbnailChecks {
    // main：只操作临时素材，保留预览文件时也不写入正式素材库。
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("media-thumbnail-check-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let imageURL = root.appendingPathComponent("wide.png")
        try makeImage(at: imageURL)
        let videoURL = root.appendingPathComponent("poster.mov")
        try await makeVideo(at: videoURL)
        let service = MediaThumbnailService()
        let imageRequest = MediaThumbnailRequest(url: imageURL, isVideo: false, maximumPixelSize: 400, cacheKey: "image")
        let picture = try await service.image(for: imageRequest)
        precondition(picture.width == 400 && picture.height == 100, "图片缩采样必须保持 4:1 原比例")
        precondition(MediaThumbnailRequest.featuredSize(width: 940, height: 520, scale: 2) == 2048)
        precondition(MediaThumbnailRequest.featuredSize(width: 2400, height: 1280, scale: 2) == 2560)
        let grid = try await service.image(for: MediaThumbnailRequest(url: imageURL, isVideo: false,
            maximumPixelSize: 2048, cacheKey: "grid"))
        let featured = try await service.image(for: MediaThumbnailRequest(url: imageURL, isVideo: false,
            maximumPixelSize: 1200, cacheKey: "featured", featured: true))
        precondition(grid.width == 1024 && featured.width == 1200 && featured.height == 300)
        let request = MediaThumbnailRequest(url: videoURL, isVideo: true, maximumPixelSize: 320, cacheKey: "video")
        async let first = service.image(for: request)
        async let second = service.image(for: request)
        let (poster, duplicate) = try await (first, second)
        precondition(poster.width == 320 && poster.height == 180, "视频封面必须保持 16:9 原比例")
        precondition(poster === duplicate, "并发同源请求应复用一次生成结果")
        try checkCache(picture: picture, poster: poster)

        let cancelled = Task { try await service.image(for: request) }
        cancelled.cancel()
        guard case .failure(let error) = await cancelled.result, error is CancellationError else { fatalError("已取消请求不应生成封面") }
        do {
            _ = try await service.image(for: MediaThumbnailRequest(url: root.appendingPathComponent("missing.mov"), isVideo: true, maximumPixelSize: 320, cacheKey: "missing"))
            fatalError("缺失素材不能生成成功")
        } catch is CancellationError { throw CancellationError() }
        catch { print("缺失素材检查：正确返回失败") }
        try await checkPartialCancellation(service: service, request: request)
        await service.cancelAll()

        if let index = CommandLine.arguments.firstIndex(of: "--preview"), CommandLine.arguments.indices.contains(index + 1) {
            let directory = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("image-thumbnail.png"))
            try NSBitmapImageRep(cgImage: poster).representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent("video-poster.png"))
            let copy = directory.appendingPathComponent("fixture.mov")
            if FileManager.default.fileExists(atPath: copy.path) { try FileManager.default.removeItem(at: copy) }
            try FileManager.default.copyItem(at: videoURL, to: copy)
        }
        print("媒体静态缩略图：全部检查通过，视频只取帧，没有创建 AVPlayer")
    }

    // makeImage：生成两端不同颜色的宽图，避免把拉伸后的图片误判为原比例缩略图。
    private static func makeImage(at url: URL) throws {
        let context = CGContext(data: nil, width: 1200, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.65, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1200, height: 300))
        context.setFillColor(CGColor(red: 0.9, green: 0.5, blue: 0.25, alpha: 1))
        context.fill(CGRect(x: 900, y: 0, width: 300, height: 300))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    // makeVideo：编码两秒静态风景测试视频，不读取任何用户视频或调用播放器。
    private static func makeVideo(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 360])
        let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 360, kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<24 {
            let deadline = Date().addingTimeInterval(5)
            while !input.isReadyForMoreMediaData {
                guard Date() < deadline else { throw CocoaError(.fileWriteUnknown) }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            guard CVPixelBufferCreate(kCFAllocatorDefault, 640, 360, kCVPixelFormatType_32ARGB, attributes as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
            context.setFillColor(CGColor(red: 0.25, green: 0.46, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 360))
            context.setFillColor(CGColor(red: 0.14, green: 0.31, blue: 0.32, alpha: 1))
            context.move(to: .zero)
            context.addLine(to: CGPoint(x: 0, y: 130))
            context.addQuadCurve(to: CGPoint(x: 640, y: 90), control: CGPoint(x: 260, y: 270))
            context.addLine(to: CGPoint(x: 640, y: 0))
            context.closePath()
            context.fillPath()
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 12)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    // checkCache：真实位图成本、同键替换、最近使用淘汰和清理版本都应符合额度。
    private static func checkCache(picture: CGImage, poster: CGImage) throws {
        let firstBitmap = NSBitmapImageRep(cgImage: picture)
        let secondBitmap = NSBitmapImageRep(cgImage: poster)
        let image = NSImage(size: firstBitmap.size)
        image.addRepresentation(firstBitmap)
        let video = NSImage(size: secondBitmap.size)
        video.addRepresentation(secondBitmap)
        let cost = firstBitmap.bytesPerRow * firstBitmap.pixelsHigh
        let cache = ThumbnailCache(maximumCount: 2, maximumBytes: 800_000)
        cache.setImage(image, forKey: "one")
        cache.setImage(image, forKey: "one")
        precondition(cache.estimatedSizeBytes() == cost, "替换同键不能重复累计成本")
        cache.setImage(video, forKey: "two")
        _ = cache.image(forKey: "one")
        cache.setImage(image, forKey: "three")
        precondition(cache.image(forKey: "two") == nil && cache.image(forKey: "one") != nil)
        precondition(cache.estimatedSizeBytes() <= 800_000)
        let revision = cache.revision
        cache.clear()
        precondition(cache.estimatedSizeBytes() == 0 && cache.revision > revision)
    }

    // checkPartialCancellation：一个界面取消时，另一个同源界面仍应成功得到封面。
    private static func checkPartialCancellation(service: MediaThumbnailService, request: MediaThumbnailRequest) async throws {
        let first = Task { try await service.image(for: request) }
        let second = Task { try await service.image(for: request) }
        try await Task.sleep(for: .milliseconds(1))
        first.cancel()
        let result = try await second.value
        precondition(result.width == 320)
        _ = await first.result
    }
}
