import SwiftUI

/// 两种布局和本地、在线作品共用同一套主图操作。切换素材时仅重建图片和视频内容。
struct DiscoveryHero<Artwork: View, Favorite: View>: View {
    let title: String
    let summary: String
    let target: YunYuDisplayTarget
    let displays: [DesktopSummary]
    let leading: Bool
    let compact: Bool
    let topInset: CGFloat
    let active: Bool
    let busy: Bool
    let videoDownload: Bool
    let download: DiscoveryDownload?
    let cancel: () -> Void
    let preview: (Bool) -> Void
    let apply: () -> Void
    let step: ((Int) -> Void)?
    @ViewBuilder let artwork: () -> Artwork
    @ViewBuilder let favorite: () -> Favorite
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var applyTitle: String { active ? "使用中" : (videoDownload ? "下载并设置动态壁纸" : "设为壁纸") }
    private var disabled: Bool { busy || active || target.screen == nil || download != nil }
    private var shade: Color { .black.opacity(reduceTransparency ? 0.88 : 0.4) }

    var body: some View {
        ZStack {
            Button { preview(false) } label: {
                artwork()
                    .overlay {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.34),
                            .init(color: .black.opacity(0.14), location: 0.6),
                            .init(color: .black.opacity(0.68), location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    .padding(.top, -topInset)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("预览\(title)")
            .onKeyPress(.space) { preview(false); return .handled }
            .contextMenu {
                Button("桌面预览", systemImage: "menubar.dock.rectangle") { preview(true) }
                Button(applyTitle, systemImage: "display", action: apply).disabled(disabled)
            }
            .disabled(download != nil)

            VStack(alignment: leading ? .leading : .trailing, spacing: 9) {
                Text(title)
                    .font(.custom("Songti SC Bold", fixedSize: compact ? 28 : 38))
                    .lineLimit(1).truncationMode(.middle)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .allowsHitTesting(false)
                HStack(spacing: 10) {
                    Text(summary).lineLimit(1).truncationMode(.tail)
                        .foregroundStyle(.white.opacity(0.9)).allowsHitTesting(false)
                    if displays.count > 1 || target.screen == nil || target.screenID != "all" {
                        displayPicker
                    }
                }.font(.callout.weight(.medium)).monospacedDigit()
                actions.padding(.top, 5)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .bottomLeading : .bottomTrailing)
            .padding(compact ? 18 : 28)
            if let step {
                HStack(spacing: 0) {
                    stepButton(-1, action: step)
                    stepButton(1, action: step)
                }
                .background(shade, in: .capsule)
                .disabled(download != nil)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .topLeading :
                        (leading ? .bottomTrailing : .bottomLeading))
                .padding(compact ? 18 : 28)
            }
        }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
    }

    /// 按钮和键盘都只切换当前主图，正在下载时保留取消入口。
    private func move(_ offset: Int) -> KeyPress.Result {
        guard let step, download == nil else { return .ignored }
        step(offset)
        return .handled
    }

    /// 显示器名称来自工具栏的同一份逐屏快照，选中只改变目标。
    private var displayPicker: some View {
        let selected = displays.first { $0.id == target.screenID }
        let name = target.screenID == "all" ? "所有屏幕" : selected?.name ?? "已断开"
        return Menu {
            Picker("显示器", selection: Binding(get: { target.screenID }, set: { target.screenID = $0 })) {
                Text("所有屏幕").tag("all")
                ForEach(displays) { display in Text(display.name).tag(display.id) }
                if selected == nil && target.screenID != "all" { Text("已断开").tag(target.screenID) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "display")
                Text(name).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .padding(.horizontal, 9).frame(height: 23).background(shade, in: .capsule)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .fixedSize().disabled(download != nil).help("应用到\(name)")
    }

    /// 下载时原位显示进度，保留一个可随时取消的按钮。
    @ViewBuilder private var actions: some View {
        if let download {
            HStack(spacing: 9) {
                let percent = download.transfer.percent
                ProgressView().controlSize(.small)
                Text(percent == 0 ? "准备中…" : percent == 100 ? "正在校验" : "下载中 \(percent)%").monospacedDigit()
                Button("取消", action: cancel).buttonStyle(.plain)
            }
            .padding(.horizontal, 15).frame(height: 35).background(shade, in: .capsule)
            .environment(\.colorScheme, .dark)
        } else {
            HStack(spacing: 9) {
                favorite()
                Button { preview(true) } label: {
                    Label("桌面预览", systemImage: "menubar.dock.rectangle")
                        .padding(.horizontal, compact ? 11 : 15).frame(height: 35)
                        .background(shade, in: .capsule)
                }
                Button(action: apply) {
                    Label(applyTitle, systemImage: active ? "checkmark" : videoDownload ? "arrow.down.circle" : "display")
                        .foregroundStyle(.black)
                        .padding(.horizontal, compact ? 11 : 16).frame(height: 35)
                        .background(.white.opacity(reduceTransparency ? 1 : 0.96), in: .capsule)
                }.disabled(disabled)
            }
            .buttonStyle(.plain).font(.headline).lineLimit(1)
        }
    }

    /// 两个切换方向合并为一个小型控件，给画面中央留出空间。
    private func stepButton(_ offset: Int, action: @escaping (Int) -> Void) -> some View {
        let label = offset < 0 ? "上一张" : "下一张"
        return Button { action(offset) } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 35).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(label).help(label)
    }
}
