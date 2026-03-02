import Foundation // 基础能力

// PexelsMediaFilter：媒体筛选类型
enum PexelsMediaFilter: String, CaseIterable, Identifiable { // 筛选枚举
    case all // 全部
    case image // 图片
    case video // 视频

    var id: String { rawValue } // 唯一 ID

    var displayName: String { // 展示名称
        switch self { // 类型映射
        case .all: return "全部" // 全部
        case .image: return "图片" // 图片
        case .video: return "视频" // 视频
        }
    }
}

// PexelsOrientation：方向筛选
enum PexelsOrientation: String, CaseIterable, Identifiable { // 方向枚举
    case all // 全部
    case landscape // 横图
    case portrait // 竖图
    case square // 方图

    var id: String { rawValue } // 唯一 ID

    var displayName: String { // 展示名称
        switch self { // 类型映射
        case .all: return "全部方向" // 全部
        case .landscape: return "横图" // 横图
        case .portrait: return "竖图" // 竖图
        case .square: return "方图" // 方图
        }
    }

    var requestValue: String? { // 接口值
        self == .all ? nil : rawValue // 全部不传
    }
}

// PexelsMediaKind：媒体实际类型
enum PexelsMediaKind: String { // 实际媒体类型
    case image // 图片
    case video // 视频

    var displayName: String { // 展示名称
        switch self { // 类型映射
        case .image: return "图片" // 图片
        case .video: return "视频" // 视频
        }
    }
}

// PexelsMediaItem：统一媒体模型（图片/视频）
struct PexelsMediaItem: Identifiable, Hashable { // 数据模型
    let id: String // 唯一 ID
    let kind: PexelsMediaKind // 媒体类型
    let title: String // 标题
    let author: String // 作者
    let detailURL: URL // 详情链接
    let previewURL: URL // 预览图地址
    let downloadURL: URL // 下载地址
    let width: Int // 宽度
    let height: Int // 高度
    let duration: Int? // 视频时长（秒）
    let sourceID: Int // Pexels 原始 ID
    let previewAspectRatio: Double? // 预览图比例（宽/高）

    var resolutionText: String { // 分辨率文本
        "\(width)x\(height)" // 返回分辨率
    }

    var durationText: String? { // 时长文本
        guard let duration else { return nil } // 图片无时长
        let minutes = duration / 60 // 分钟
        let seconds = duration % 60 // 秒
        return String(format: "%d:%02d", minutes, seconds) // 格式化
    }
}
