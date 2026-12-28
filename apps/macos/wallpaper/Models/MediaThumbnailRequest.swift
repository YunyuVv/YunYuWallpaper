import Foundation

// MediaThumbnailRequest：传给后台的值快照，模型和安全访问令牌始终留在主 actor。
nonisolated struct MediaThumbnailRequest: Hashable, Sendable {
    let url: URL
    let isVideo: Bool
    let maximumPixelSize: Int
    let cacheKey: String
}
