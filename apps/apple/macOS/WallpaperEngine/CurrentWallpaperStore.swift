import Foundation // 基础能力
import Observation // @Observable

// CurrentWallpaperStore：记录当前正在使用的壁纸
@MainActor
@Observable
final class CurrentWallpaperStore { // 当前壁纸状态
    static let shared = CurrentWallpaperStore() // 单例
    private(set) var currentItemID: UUID? // 当前素材 ID
    private(set) var currentType: String? // 当前类型（image/video）

    private(set) var playingVideoIDs: Set<UUID> = []

    /// 低功耗预览按所有正在播放的屏幕判定，最近操作的素材可能是一张图片。
    func updateVideos(_ ids: Set<UUID>) {
        if ids != playingVideoIDs { playingVideoIDs = ids }
    }

    // setCurrent：设置当前壁纸
    func setCurrent(item: MediaItem) { // 设置当前壁纸
        currentItemID = item.id // 更新 ID
        currentType = item.typeRaw // 更新类型
        NotificationCenter.default.post(name: .currentWallpaperDidChange, object: self) // 通知变化
    }

    // clear：清空当前壁纸
    func clear() { // 清空
        currentItemID = nil // 清空 ID
        currentType = nil // 清空类型
        NotificationCenter.default.post(name: .currentWallpaperDidChange, object: self) // 通知变化
    }
}

// Notification 扩展：当前壁纸变化通知
extension Notification.Name { // 通知扩展
    static let currentWallpaperDidChange = Notification.Name("CurrentWallpaperStore.didChange") // 通知名
}
