import SwiftUI // SwiftUI

// PexelsWaterfallLayout：瀑布流布局（短列优先）
struct PexelsWaterfallLayout: Layout { // 自定义布局
    var columns: Int // 列数
    var spacing: CGFloat // 间距

    func sizeThatFits( // 计算整体尺寸
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? 0 // 容器宽度
        if width <= 0 || subviews.isEmpty { // 无有效宽度或无子项
            return CGSize(width: max(width, 0), height: 0) // 返回空高度
        }
        let frames = computeFrames(width: width, subviews: subviews) // 计算所有子项位置
        let height = frames.map(\.maxY).max() ?? 0 // 取最大 Y 作为总高度
        return CGSize(width: width, height: height) // 返回总尺寸
    }

    func placeSubviews( // 摆放子视图
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        if subviews.isEmpty { return } // 无子项直接返回
        let frames = computeFrames(width: bounds.width, subviews: subviews) // 计算布局
        for (index, subview) in subviews.enumerated() { // 遍历子项
            guard index < frames.count else { continue } // 边界保护
            let frame = frames[index] // 当前 frame
            subview.place( // 放置子项
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), // 左上角坐标
                proposal: ProposedViewSize(width: frame.width, height: frame.height) // 提供尺寸
            )
        }
    }

    private func computeFrames(width: CGFloat, subviews: Subviews) -> [CGRect] { // 计算子项 frame
        let safeColumns = max(columns, 1) // 至少一列
        let totalSpacing = CGFloat(max(safeColumns - 1, 0)) * spacing // 列间距总和
        let itemWidth = max((width - totalSpacing) / CGFloat(safeColumns), 1) // 单列宽度
        var columnHeights = Array(repeating: CGFloat(0), count: safeColumns) // 每列当前高度
        var frames: [CGRect] = [] // 结果 frame 列表
        frames.reserveCapacity(subviews.count) // 预分配容量

        for subview in subviews { // 遍历子项
            let targetColumn = shortestColumn(in: columnHeights) // 找最短列
            let originX = CGFloat(targetColumn) * (itemWidth + spacing) // X 坐标
            let originY = columnHeights[targetColumn] // Y 坐标
            let size = subview.sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)) // 按列宽测量高度
            let frame = CGRect(x: originX, y: originY, width: itemWidth, height: size.height) // 生成 frame
            frames.append(frame) // 记录 frame
            columnHeights[targetColumn] = frame.maxY + spacing // 更新列高度
        }

        return frames // 返回所有 frame
    }

    private func shortestColumn(in heights: [CGFloat]) -> Int { // 找最短列索引
        var index = 0 // 默认第 0 列
        var minValue = heights.first ?? 0 // 默认最小值
        for (i, value) in heights.enumerated() { // 遍历列高度
            if value < minValue { // 更短则更新
                minValue = value // 更新最小高度
                index = i // 更新索引
            }
        }
        return index // 返回最短列
    }
}
