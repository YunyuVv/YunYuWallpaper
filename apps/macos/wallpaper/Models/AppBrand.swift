import Foundation

/// 统一使用系统选中的应用显示名，文件名和内部数据标识保持独立。
enum AppBrand {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "云屿壁纸"
    static let repositoryURL = URL(string: "https://github.com/YunyuVv/YunYuWallpaper")!
    // 仅作为未配置过更新源时的默认值，保留用户已经保存的地址。
    static let updateFeedURL = "https://raw.githubusercontent.com/YunyuVv/YunYuWallpaper/refs/heads/main/version/version.json"
}
