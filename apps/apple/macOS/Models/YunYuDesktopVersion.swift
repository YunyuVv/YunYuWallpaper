import Foundation

/// macOS 的本地素材与屏幕选项不进入共享图库。
extension YunYuDetail {
    /// 从动态壁纸进入时优先视频，其余情况按屏幕选择图片，缺少对应版本时保留原有回退策略。
    func recommendedVersion(screens: [CGSize], fitMode: FitMode, preferVideo: Bool = false) -> YunYuAsset? {
        let choices = versions
        if preferVideo, let video = choices.first(where: { $0.isVideo && $0.fileExtension != nil }) {
            return video
        }
        let images = choices.filter { !$0.isVideo && $0.fileExtension != nil }
        let targets = screens.filter { $0.width > 0 && $0.height > 0 }
        guard !targets.isEmpty, !images.isEmpty else { return images.first ?? choices.first }
        // 适应模式以先碰到的边为准，充满或拉伸时两条边都须满足。
        return images.map { asset in
            let scale = targets.reduce(CGFloat(1)) { worst, screen in
                let x = screen.width / CGFloat(asset.width)
                let y = screen.height / CGFloat(asset.height)
                return max(worst, fitMode == .fit ? min(x, y) : max(x, y))
            }
            return (asset, scale)
        }.min { lhs, rhs in
            (lhs.1, lhs.0.width * lhs.0.height, lhs.0.sizeBytes) <
            (rhs.1, rhs.0.width * rhs.0.height, rhs.0.sizeBytes)
        }?.0
    }
}
