import SwiftData
import SwiftUI

/// 只取最近 200 次可再次使用的逐屏记录，素材已移除的旧记录仍可在诊断页查看。
struct WallpaperHistoryView: View {
    let target: YunYuDisplayTarget
    let busy: Bool
    let onPreview: (GalleryPreview) -> Void
    let onApply: (MediaItem, String) -> Void

    private static var recent: FetchDescriptor<History> {
        var request = FetchDescriptor<History>(
            predicate: #Predicate { $0.media != nil && $0.error == nil },
            sortBy: [SortDescriptor(\.appliedAt, order: .reverse), SortDescriptor(\.screenID)])
        request.fetchLimit = 200
        return request
    }

    @Query(WallpaperHistoryView.recent) private var entries: [History]

    var body: some View {
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.appliedAt) }
        List {
            ForEach(groups.keys.sorted(by: >), id: \.self) { date in
                Section(dayTitle(date)) {
                    ForEach(groups[date] ?? []) { entry in
                        if let item = entry.media { row(entry, item: item) }
                    }
                }
            }
        }
        .listStyle(.inset)
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("暂无使用记录", systemImage: "clock.arrow.circlepath")
            }
        }
        .navigationTitle("最近使用")
        .onAppear { target.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            target.refresh()
        }
    }

    /// 按本地日历分组，行内只显示时间和来源，窄窗口也能留出操作空间。
    private func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(date: .abbreviated, time: .omitted)
    }

    /// 快速应用仅指向记录中的原屏。原屏断开时仍能点缩略图进预览，手动选择其他显示器。
    private func row(_ entry: History, item: MediaItem) -> some View {
        let screen = target.screens.first { ScreenHelper.screenIdentifier($0) == entry.screenID }
        let name = item.fileURL.deletingPathExtension().lastPathComponent
        return HStack(spacing: 14) {
            Button {
                target.screenID = entry.screenID
                if let preview = GalleryPreview(item: item, in: [item], desktop: true) { onPreview(preview) }
            } label: {
                MediaThumbnailView(item: item, maximumPixelSize: 240)
                    .frame(width: 100, height: 62)
                    .clipShape(.rect(cornerRadius: 7))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览\(name)")
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.headline).lineLimit(1).truncationMode(.middle)
                Label(screen.map { "\($0.localizedName) · \(entry.screenID)" } ?? "显示器 \(entry.screenID) 已断开",
                      systemImage: "display")
                    .lineLimit(1).truncationMode(.middle)
                Text("\(entry.appliedAt.formatted(date: .omitted, time: .shortened)) · \(entry.result)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("再次应用") { onApply(item, entry.screenID) }
                .disabled(busy || screen == nil)
        }
        .padding(.vertical, 6)
    }
}

/// 提示停留四秒。撤销注册到当前窗口的系统撤销管理器，避免占用搜索框和设置输入框的 ⌘Z。
struct WallpaperFeedback: View {
    let changes: WallpaperChanges
    @Environment(\.modelContext) private var context
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        ZStack {
            if let notice = changes.notice {
                HStack(spacing: 14) {
                    Text(notice.text)
                    if changes.undoID != nil {
                        Button("撤销") { changes.requestUndo(in: context) }
                            .disabled(changes.busy)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .glassPanel(cornerRadius: 14)
                .padding(.bottom, 18)
                .task(id: notice.id) {
                    try? await Task.sleep(for: .seconds(max(0, notice.expires.timeIntervalSinceNow)))
                    guard !Task.isCancelled else { return }
                    changes.dismiss(notice.id)
                }
            }
        }
        .onChange(of: changes.undoID, initial: true) {
            guard let undoManager else { return }
            undoManager.removeAllActions(withTarget: changes)
            guard let id = changes.undoID else { return }
            let context = context
            undoManager.registerUndo(withTarget: changes) { service in
                guard service.undoID == id else { return }
                service.requestUndo(in: context)
            }
            undoManager.setActionName("更换壁纸")
        }
    }
}
