import AppKit
import SwiftUI
import SwiftData

/// 菜单栏控制窗直接读取当前屏幕和本地素材，不为大图或视频启动额外播放器。
struct MenuBarContentView: View {
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.system
    @Environment(\.modelContext) private var context
    @Query private var items: [MediaItem]
    @Query(WallpaperHistoryView.recent) private var history: [History]
    @State private var screens: [DesktopSummary] = []
    @State private var selected = ""
    @State private var videoActive = false
    @State private var paused = false
    @State private var failure: String?
    private let changes = WallpaperChanges.shared
    var readScreens: @MainActor ([MediaItem]) -> [DesktopSummary] = DesktopSummary.read

    /// 只沿选中显示器的历史回退，跳过已移除的文件和连续重复的当前图。
    static func previous(in history: [History], for screen: DesktopSummary) -> MediaItem? {
        // 回退同样写入最近使用，但只回到已有位置，不能把刚离开的壁纸当成新的上一张。
        var path: [MediaItem] = []
        for entry in history.reversed() where entry.screenID == screen.id && entry.error == nil {
            guard let item = entry.media, item.id != path.last?.id else { continue }
            if entry.result == WallpaperChanges.Origin.previous.rawValue,
               let index = path.lastIndex(where: { $0.id == item.id }) {
                path.removeSubrange((index + 1)...)
            } else {
                path.append(item)
            }
        }
        return path.last { $0.id != screen.itemID }
    }

    var body: some View {
        VStack(spacing: 12) {
            if let screen = screens.first(where: { $0.id == selected }) {
                desktop(screen)
            }
            if let failure { Text(failure).foregroundStyle(.red).font(.caption).lineLimit(2) }
            if videoActive {
                Button(paused ? "继续播放动态壁纸" : "暂停动态壁纸", systemImage: paused ? "play.fill" : "pause.fill") {
                    if paused { MenuBarActions.resumeVideoWallpaper() }
                    else { MenuBarActions.pauseVideoWallpaper() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            RotationHoldToggle().toggleStyle(.switch).controlSize(.small)
            if changes.undoID != nil {
                Button("撤销更换壁纸", systemImage: "arrow.uturn.backward") { changes.requestUndo(in: context) }
                    .disabled(changes.busy).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack(spacing: 14) {
                Button("打开云屿壁纸", action: MenuBarActions.showMainWindow).buttonStyle(.borderedProminent)
                Spacer()
                Button("导入素材", systemImage: "plus") { MenuBarActions.importMedia(in: context) }
                    .labelStyle(.iconOnly).help("导入素材")
                SettingsLink { Image(systemName: "gearshape") }.help("设置").accessibilityLabel("设置")
                Button("退出", systemImage: "power", action: MenuBarActions.quitApp).labelStyle(.iconOnly).help("退出")
            }
        }
        .buttonStyle(.plain).padding(16).frame(width: 332)
        .tint(ThemeColor.color(from: themeColorHex))
        .onAppear { failure = nil; refresh() }
        .onChange(of: items.count) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .currentWallpaperDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: VideoWallpaperService.stateDidChange)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in refresh() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in refresh() }
    }

    /// 缩略图和操作始终指向同一屏幕，系统桌面未入库时不允许误收藏。
    @ViewBuilder private func desktop(_ screen: DesktopSummary) -> some View {
        let current = items.first { $0.id == screen.itemID }
        let previous = Self.previous(in: history, for: screen)
        ZStack(alignment: .bottomLeading) {
            if let current {
                MediaThumbnailView(item: current, maximumPixelSize: 640)
            } else {
                Color.secondary.opacity(0.16).overlay { Image(systemName: "display").font(.largeTitle) }
            }
            LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
            Text(current?.discoveryTitle ?? "当前桌面").font(.custom("Songti SC Bold", size: 21))
                .lineLimit(1).foregroundStyle(.white).padding(12)
        }
        .frame(height: 162).clipShape(.rect(cornerRadius: 12))
        HStack {
            if screens.count > 1 {
                Picker("显示器", selection: $selected) {
                    ForEach(screens) { Text($0.name).tag($0.id) }
                }.labelsHidden().pickerStyle(.menu).buttonStyle(.bordered)
            } else {
                Label(screen.name, systemImage: "display").lineLimit(1)
            }
            Spacer()
            Text(screen.resolution).foregroundStyle(.secondary).font(.caption)
        }
        HStack {
            Button("上一张", systemImage: "backward.end.fill") {
                if let previous { apply(previous, screen: screen.id, origin: .previous) }
            }.disabled(previous == nil)
            Spacer()
            Button("随机换一张", systemImage: "shuffle") {
                let choices = items.filter { $0.id != screen.itemID }
                if let item = choices.randomElement() { apply(item, screen: screen.id, origin: .random) }
            }.disabled(!items.contains { $0.id != screen.itemID })
            Spacer()
            let saved = current?.isFavorite == true
            Button(saved ? "取消收藏" : "收藏", systemImage: saved ? "heart.fill" : "heart") {
                guard let current else { return }
                do { try DiscoverySample.toggleFavorite(current, in: context); failure = nil }
                catch { failure = "无法保存收藏" }
            }
            .labelStyle(.iconOnly).help(saved ? "取消收藏" : "收藏")
            .disabled(current == nil).foregroundStyle(saved ? Color.pink : .primary)
        }
        .buttonStyle(.bordered).disabled(changes.busy)
    }

    /// 校验屏幕仍连接，沿用主窗口的历史、撤销和错误处理。
    private func apply(_ item: MediaItem, screen: String, origin: WallpaperChanges.Origin) {
        failure = nil
        Task {
            do { try await changes.apply(item, to: screen, fit: .fill, origin: origin, in: context) }
            catch { if !(error is CancellationError) { failure = error.localizedDescription } }
            refresh()
        }
    }

    /// 用户选择的显示器断开后回落到主屏，绝不隐式扩大成全部屏幕。
    private func refresh() {
        screens = readScreens(items)
        if !screens.contains(where: { $0.id == selected }) { selected = screens.first?.id ?? "" }
        videoActive = VideoWallpaperService.shared.isActive
        paused = VideoWallpaperService.shared.isManuallyPaused
    }
}
