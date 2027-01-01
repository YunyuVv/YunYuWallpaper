import AppKit
import SwiftUI

/// 每块屏幕只记录可验证的本地素材标识，系统默认壁纸或未知文件保留显示器占位。
struct DesktopSummary: Identifiable, Equatable {
    let id: String
    let name: String
    let resolution: String
    let itemID: UUID?
    var fit: FitMode? = nil

    /// 优先显示实际播放的视频，否则仅在系统桌面原图命中本地素材时显示缩略图。
    static func read(items: [MediaItem]) -> [DesktopSummary] {
        let screens = NSScreen.screens
        return screens.map { screen in
            let id = ScreenHelper.screenIdentifier(screen)
            let video = VideoWallpaperService.shared.playingItemID(on: id)
            let source = DesktopAtmosphereService.shared.originalImage(for: id)
            let path = source?.url.standardizedFileURL.path
            let local = video ?? items.first { $0.type == .image && $0.fileURL.standardizedFileURL.path == path }?.id
            let size = screen.frame.size
            let scale = screen.backingScaleFactor
            let duplicate = screens.filter { $0.localizedName == screen.localizedName }.count > 1
            let name = duplicate ? "\(screen.localizedName) · \(id)" : screen.localizedName
            return DesktopSummary(id: id, name: name,
                resolution: "\(Int(size.width * scale)) × \(Int(size.height * scale))", itemID: local, fit: video == nil ? source.flatMap { FitMode(rawValue: $0.options.fit.rawValue) } : nil)
        }
    }
}

/// 标题栏的显示器菜单复用系统桌面状态，选中屏幕后先预览，不会直接更换壁纸。
struct DesktopMenu: View {
    let items: [MediaItem]
    let target: YunYuDisplayTarget
    let open: (MediaItem?) -> Void
    @Binding var displays: [DesktopSummary]

    var body: some View {
        Menu("当前桌面", systemImage: "display") {
            ForEach(displays) { display in
                let item = items.first { $0.id == display.itemID }
                let subtitle = item?.discoveryTitle ?? display.resolution
                Button {
                    target.refresh()
                    target.screenID = display.id
                    open(item)
                } label: {
                    Label("\(display.name) · \(subtitle)", systemImage: target.screenID == display.id ? "checkmark" : "display")
                }
            }
        }
        .help("按显示器预览当前桌面")
        .onChange(of: items.count, initial: true) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .currentWallpaperDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VideoWallpaperService.stateDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in refresh() }
    }

    /// 只有已确认的屏幕状态变化才触发列表刷新。
    private func refresh() {
        if target.screens != NSScreen.screens { target.refresh() }
        let current = DesktopSummary.read(items: items)
        if displays != current { displays = current }
    }
}
