import Foundation

// MediaThumbnailRequest：传给后台的值快照，模型和安全访问令牌始终留在主 actor。
nonisolated struct MediaThumbnailRequest: Hashable, Sendable {
    let url: URL
    let isVideo: Bool
    let maximumPixelSize: Int
    let cacheKey: String
    var featured = false

    /// 只有当前主图允许超过网格上限。按 256 像素分档，拖动窗口时避免逐点重新解码。
    static func featuredSize(width: CGFloat, height: CGFloat, scale: CGFloat) -> Int {
        let longest = max(width, height) * scale
        return Int(min(2560, max(1024, ceil(longest / 256) * 256)))
    }
}
