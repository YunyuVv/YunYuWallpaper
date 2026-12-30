import AppKit
import SwiftUI

/// 沿用原偏好值，之前开启仅图标侧栏的用户直接升级为沉浸模式。
enum MainSidebarLayout: String, CaseIterable, Identifiable {
    case standard
    case immersive = "compact"
    static let storageKey = "mainSidebarLayout"
    var id: Self { self }
    var title: String { self == .standard ? "标准模式" : "沉浸模式" }
}

/// 每块屏幕只记录可验证的本地素材标识，系统默认壁纸或未知文件保留显示器占位。
struct DesktopSummary: Identifiable, Equatable {
    let id: String
    let name: String
    let resolution: String
    let itemID: UUID?

    /// 优先显示实际播放的视频，否则仅在系统桌面原图命中本地素材时显示缩略图。
    static func read(items: [MediaItem]) -> [DesktopSummary] {
        let screens = NSScreen.screens
        return screens.map { screen in
            let id = ScreenHelper.screenIdentifier(screen)
            let video = VideoWallpaperService.shared.playingItemID(on: id)
            let path = DesktopAtmosphereService.shared.originalImageURL(for: id)?.standardizedFileURL.path
            let local = video ?? items.first { $0.type == .image && $0.fileURL.standardizedFileURL.path == path }?.id
            let size = screen.frame.size
            let scale = screen.backingScaleFactor
            let duplicate = screens.filter { $0.localizedName == screen.localizedName }.count > 1
            let name = duplicate ? "\(screen.localizedName) · \(id)" : screen.localizedName
            return DesktopSummary(id: id, name: name,
                resolution: "\(Int(size.width * scale)) × \(Int(size.height * scale))", itemID: local)
        }
    }
}

/// 侧栏在桌面、空间或屏幕变更时更新。只读素材和系统信息，不轮询也不截屏。
struct DesktopSidebar: View {
    let items: [MediaItem]
    @Environment(\.colorScheme) private var colorScheme
    let target: YunYuDisplayTarget
    let floating: Bool
    let open: (MediaItem?) -> Void
    @State private var displays: [DesktopSummary] = []

    var body: some View {
        Section {
            ForEach(displays) { display in
                let item = items.first { $0.id == display.itemID }
                Button {
                    target.refresh()
                    target.screenID = display.id
                    open(item)
                } label: {
                    HStack(spacing: 9) {
                        Group {
                            if let item {
                                MediaThumbnailView(item: item, maximumPixelSize: 160)
                            } else {
                                Image(systemName: "display").font(.title2).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: floating ? 34 : 46, height: floating ? 22 : 29)
                        .clipShape(.rect(cornerRadius: 5))
                        .overlay {
                            if floating, target.screenID == display.id {
                                RoundedRectangle(cornerRadius: 6).stroke(.tint, lineWidth: 2).padding(-2)
                            }
                        }
                        if !floating {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(display.name).font(.callout).lineLimit(1).truncationMode(.middle)
                                Text(item?.fileURL.deletingPathExtension().lastPathComponent ?? display.resolution)
                                    .font(.caption).lineLimit(1).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            if target.screenID == display.id {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                    }
                    .padding(.vertical, 5).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("为\(display.name)预览壁纸")
                .accessibilityLabel("当前桌面，\(display.name)")
                .accessibilityValue(item?.fileURL.deletingPathExtension().lastPathComponent ?? display.resolution)
                .accessibilityAddTraits(target.screenID == display.id ? .isSelected : [])
            }
            .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
        } header: {
            if floating {
                Divider().frame(width: 26).padding(.vertical, 5)
            } else {
                Text("当前桌面").foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.66) : Color.black.opacity(0.55))
            }
        }
        .onChange(of: items.count, initial: true) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .currentWallpaperDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VideoWallpaperService.stateDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in refresh() }
    }

    /// 只有已确认的屏幕状态变化才触发列表刷新。
    private func refresh() {
        let current = DesktopSummary.read(items: items)
        if displays != current { displays = current }
    }
}
