import Foundation
import CoreGraphics

// SeasonalAtmosphereMode：桌面模式合成静态图片，窗口模式保留当前窗口挂件。
nonisolated enum SeasonalAtmosphereMode: String, CaseIterable, Identifiable, Sendable {
    case desktop
    case window
    var id: String { rawValue }
    var title: String { self == .desktop ? "桌面氛围" : "窗口装饰" }
    static let preferenceKey = "seasonalAtmosphereMode"

    // selection：缺失或非法设置使用低干扰的桌面模式。
    static func selection(in defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .desktop
    }
}

// DesktopAtmosphereIntensity：只改变合成图案的浓淡，不引入动画或持续重绘。
nonisolated enum DesktopAtmosphereIntensity: String, CaseIterable, Identifiable, Codable, Sendable {
    case subtle
    case standard
    var id: String { rawValue }
    var title: String { self == .subtle ? "轻微" : "标准" }
    var opacity: CGFloat { self == .subtle ? 0.32 : 0.56 }
    static let preferenceKey = "seasonalAtmosphereIntensity"

    // selection：缺失或非法强度默认轻微。
    static func selection(in defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: preferenceKey) ?? "") ?? .subtle
    }
}

// DesktopImageFit：合成器使用的值类型适配模式，后台不访问 SwiftData 或 UI 模型。
nonisolated enum DesktopImageFit: String, Codable, Sendable {
    case fill, fit, stretch, center, tile
}

// DesktopImageOptions：保存系统公开的壁纸选项，关闭时恢复原有显示方式。
nonisolated struct DesktopImageOptions: Codable, Equatable, Sendable {
    var scaling: UInt
    var allowsClipping: Bool
    var background: [Double] = [0, 0, 0, 1]
    var fit: DesktopImageFit
}

// DesktopImageSource：原图与显示选项的快照，不携带 ModelContext、NSImage 或 NSScreen。
nonisolated struct DesktopImageSource: Codable, Equatable, Sendable {
    let url: URL
    let options: DesktopImageOptions
    var bookmarkData: Data? = nil // 用户选择图片时保存访问书签，支持后续换季和恢复
}

// DesktopAtmosphereDisplay：主线程读取屏幕后传递给合成器的几何快照。
nonisolated struct DesktopAtmosphereDisplay: Codable, Equatable, Sendable {
    let id: String
    let size: CGSize
    let pixelSize: CGSize
    let visibleRect: CGRect

    // boundedPixelSize：最高约 1600 万像素，避免超大显示设置产生无界中间位图。
    var boundedPixelSize: CGSize {
        let factor = min(1, sqrt(16_777_216 / max(1, pixelSize.width * pixelSize.height)))
        return CGSize(width: max(1, floor(pixelSize.width * factor)), height: max(1, floor(pixelSize.height * factor)))
    }
}

// DesktopAtmosphereConfiguration：仅在实际配置变化时触发桌面合成。
nonisolated struct DesktopAtmosphereConfiguration: Equatable, Sendable {
    let enabled: Bool
    let season: WindowDecorationSeason
    let intensity: DesktopAtmosphereIntensity
}

// DesktopAtmosphereRecord：记录每块屏幕的原壁纸和当前合成输出，用于关闭及重启恢复。
nonisolated struct DesktopAtmosphereRecord: Codable, Sendable {
    let source: DesktopImageSource
    let appliedURL: URL
}
