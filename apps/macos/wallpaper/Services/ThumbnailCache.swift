import AppKit // 使用 NSImage
import Foundation // 基础类型
import Observation // 缓存大小供设置界面观察

// ThumbnailCache：缩略图缓存
@MainActor
@Observable
final class ThumbnailCache {
    static let shared = ThumbnailCache() // 单例
    @ObservationIgnored private var images: [String: NSImage] = [:]
    @ObservationIgnored private var costs: [String: Int] = [:]
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private let maximumCount: Int
    @ObservationIgnored private let maximumBytes: Int
    private var totalBytes = 0
    private(set) var revision = 0 // 清理后旧任务不再写回缓存

    // init：按数量和实际位图字节限制缓存，检查可注入较小额度。
    init(maximumCount: Int = 160, maximumBytes: Int = 32 * 1024 * 1024) {
        self.maximumCount = max(1, maximumCount)
        self.maximumBytes = max(1, maximumBytes)
    }

    func image(forKey key: String) -> NSImage? { // 获取缓存
        guard let image = images[key] else { return nil }
        order.removeAll { $0 == key }
        order.append(key)
        return image
    }

    func setImage(_ image: NSImage, forKey key: String) { // 设置缓存
        if let oldCost = costs.removeValue(forKey: key) { totalBytes -= oldCost }
        images.removeValue(forKey: key)
        order.removeAll { $0 == key }
        let cost = estimateBytes(for: image)
        guard cost <= maximumBytes else { return }
        images[key] = image
        costs[key] = cost
        order.append(key)
        totalBytes += cost
        while images.count > maximumCount || totalBytes > maximumBytes {
            let oldest = order.removeFirst()
            images.removeValue(forKey: oldest)
            totalBytes -= costs.removeValue(forKey: oldest) ?? 0
        }
    }

    func clear() { // 清空缓存
        images.removeAll()
        costs.removeAll()
        order.removeAll()
        totalBytes = 0 // 重置大小
        revision += 1
    }

    func estimatedSizeBytes() -> Int { // 获取估算大小
        totalBytes // 返回估算
    }

    private func estimateBytes(for image: NSImage) -> Int { // 估算大小
        let bitmapBytes = image.representations.compactMap { $0 as? NSBitmapImageRep }.reduce(0) { $0 + $1.bytesPerRow * $1.pixelsHigh }
        if bitmapBytes > 0 { return bitmapBytes }
        let size = image.size // 图片尺寸
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0 // 缩放
        let width = Int(size.width * scale) // 宽
        let height = Int(size.height * scale) // 高
        return max(width * height * 4, 1) // 估算 RGBA
    }
}
