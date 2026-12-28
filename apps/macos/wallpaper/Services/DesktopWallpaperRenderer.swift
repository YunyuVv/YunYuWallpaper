import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

// DesktopImageRendering：后台合成接口，检查可注入可控延迟来验证过期结果防护。
nonisolated protocol DesktopImageRendering: Sendable {
    func render(source: DesktopImageSource, display: DesktopAtmosphereDisplay, season: WindowDecorationSeason, intensity: DesktopAtmosphereIntensity) async throws -> URL
    func trim(protecting urls: Set<URL>) async throws
    func isGeneratedImage(_ url: URL) async -> Bool
}

// DesktopWallpaperRenderer：后台一次合成屏幕比例图片，完成后只保留 URL，不常驻全屏位图。
actor DesktopWallpaperRenderer: DesktopImageRendering {
    private let directory: URL
    private let maximumFiles: Int
    private let maximumBytes: Int

    // init：生产使用独立缓存目录，检查可注入临时目录和较小缓存上限。
    init(directory: URL, maximumFiles: Int = 8, maximumBytes: Int = 96 * 1024 * 1024) {
        self.directory = directory
        self.maximumFiles = maximumFiles
        self.maximumBytes = maximumBytes
    }

    // render：缓存键包含原图版本及所有绘制参数，相同输入直接复用文件。
    func render(source: DesktopImageSource, display: DesktopAtmosphereDisplay, season: WindowDecorationSeason, intensity: DesktopAtmosphereIntensity) throws -> URL {
        try Task.checkCancellation()
        var sourceURL = source.url
        if let bookmark = source.bookmarkData {
            var stale = false
            sourceURL = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
        let values = try sourceURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let key = "v1|\(sourceURL.resolvingSymlinksInPath().standardizedFileURL.path)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(values.fileSize ?? 0)|\(display)|\(source.options)|\(season.rawValue)|\(intensity.rawValue)"
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
        let output = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: output.path) { return output }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try autoreleasepool {
            let imageSource = CGImageSourceCreateWithURL(sourceURL as CFURL, nil)
            guard let imageSource else { throw failure("无法读取图片壁纸") }
            let pixels = display.boundedPixelSize
            let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] ?? [:]
            let sourceWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 1
            let sourceHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 1
            let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber)?.doubleValue ?? 72
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            let rotated = (5...8).contains(orientation)
            let naturalSize = CGSize(width: (rotated ? sourceHeight : sourceWidth) * 72 / max(1, dpi), height: (rotated ? sourceWidth : sourceHeight) * 72 / max(1, dpi))
            let decodeSize = min(8192, max(pixels.width, pixels.height))
            let decodeOptions: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: decodeSize, kCGImageSourceShouldCacheImmediately: true]
            guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, decodeOptions as CFDictionary),
                  let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw failure("无法创建壁纸合成图片") }
            let bounds = CGRect(origin: .zero, size: pixels)
            let rgba = source.options.background.count == 4 ? source.options.background : [0, 0, 0, 1]
            context.setFillColor(CGColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3]))
            context.fill(bounds)
            context.interpolationQuality = .high
            let imageSize = CGSize(width: image.width, height: image.height)
            var drawSize = pixels
            switch source.options.fit {
            case .fill, .fit:
                let ratios = [pixels.width / imageSize.width, pixels.height / imageSize.height]
                let factor = source.options.fit == .fill ? ratios.max()! : ratios.min()!
                drawSize = CGSize(width: imageSize.width * factor, height: imageSize.height * factor)
            case .center, .tile:
                drawSize = CGSize(width: naturalSize.width * pixels.width / display.size.width, height: naturalSize.height * pixels.height / display.size.height)
            case .stretch: break
            }
            let rect = CGRect(x: (pixels.width - drawSize.width) / 2, y: (pixels.height - drawSize.height) / 2, width: drawSize.width, height: drawSize.height)
            if source.options.fit == .tile { context.draw(image, in: rect, byTiling: true) }
            else { context.draw(image, in: rect) }
            try Task.checkCancellation()
            context.saveGState()
            context.scaleBy(x: pixels.width / display.size.width, y: pixels.height / display.size.height)
            DesktopSeasonArtwork.draw(in: context, display: display, season: season, intensity: intensity)
            context.restoreGState()
            guard let result = context.makeImage(), let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw failure("无法保存壁纸合成缓存") }
            CGImageDestinationAddImage(destination, result, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw failure("壁纸合成缓存写入失败") }
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: output)
        return output
    }

    // trim：只删除未被当前屏幕引用的生成文件，保护系统正在显示的壁纸。
    func trim(protecting urls: Set<URL>) throws {
        let protectedPaths = Set(urls.map { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var entries = try files.filter { $0.pathExtension == "jpg" }.map { url in
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (url: url, size: values.fileSize ?? 0, date: values.contentModificationDate ?? .distantPast)
        }.sorted { $0.date < $1.date }
        var bytes = entries.reduce(0) { $0 + $1.size }
        while entries.count > maximumFiles || bytes > maximumBytes {
            guard let index = entries.firstIndex(where: { !protectedPaths.contains($0.url.resolvingSymlinksInPath().standardizedFileURL.path) }) else { break }
            let entry = entries.remove(at: index)
            try FileManager.default.removeItem(at: entry.url)
            bytes -= entry.size
        }
    }

    // isGeneratedImage：识别本功能生成文件，恢复记录异常时不能将其再次当作原图叠加。
    func isGeneratedImage(_ url: URL) -> Bool {
        let base = directory.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix(base) && url.pathExtension == "jpg" && url.deletingPathExtension().lastPathComponent.count == 64
    }

    // failure：返回可在应用日志和设置状态中展示的中文错误。
    private func failure(_ message: String) -> NSError {
        NSError(domain: "DesktopWallpaperRenderer", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
