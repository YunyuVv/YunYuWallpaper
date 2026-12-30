import AppKit // 使用 NSWorkspace 设置壁纸
import UniformTypeIdentifiers // 判断文件类型

// WallpaperService：设置系统图片壁纸
struct WallpaperService {
    // WallpaperError：壁纸相关错误
    enum WallpaperError: Error {
        case invalidImage(String) // 图片无效
        case notSupported // 功能不支持
        case setFailed(String) // 设置失败
    }

    // applyImage：设置图片壁纸
    static func applyImage(url: URL, to screenID: String?, fitMode: FitMode,
                           desktop: DesktopAtmosphereService, onApplied: (String) -> Void) async throws {
        LogCenter.log("[壁纸] 准备设置图片壁纸：\(url.lastPathComponent)") // 关键步骤日志

        guard FileManager.default.fileExists(atPath: url.path) else { // 判断文件是否存在
            throw WallpaperError.invalidImage("文件不存在或不可访问。") // 抛出错误
        }

        let type = UTType(filenameExtension: url.pathExtension) // 获取文件类型
        guard type?.conforms(to: .image) == true else { // 判断是否为图片
            throw WallpaperError.invalidImage("当前文件不是有效的图片格式。") // 抛出错误
        }

        try await desktop.applyImage(url: url, to: screenID,
                                     fitMode: DesktopImageFit(rawValue: fitMode.rawValue) ?? .fill, onApplied: onApplied)

        LogCenter.log("[壁纸] 图片壁纸设置完成") // 关键步骤日志
    }

    // applyVideoPlaceholder：视频壁纸占位
    static func applyVideoPlaceholder() throws {
        throw WallpaperError.notSupported // 暂不支持
    }

}

// LocalizedError：提供中文错误描述
extension WallpaperService.WallpaperError: LocalizedError {
    var errorDescription: String? { // 返回错误提示
        switch self { // 按错误类型返回
        case .invalidImage(let message):
            return message // 无效图片提示
        case .notSupported:
            return "当前功能暂不支持。" // 功能不支持提示
        case .setFailed(let message):
            return "系统设置壁纸失败：\(message)" // 设置失败提示
        }
    }
}
