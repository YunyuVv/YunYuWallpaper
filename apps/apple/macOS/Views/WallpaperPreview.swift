import AppKit
import SwiftUI

/// 主窗口和所有预览共享用户明确选定的屏幕。屏幕拔出后保留失效选择，禁止回退到全屏应用。
@Observable
final class YunYuDisplayTarget {
    var screenID = "all"
    var fitMode: FitMode = .fill
    private(set) var screens = NSScreen.screens

    /// 屏幕参数变化后同步更新选项、构图比例和在线规格推荐。
    func refresh() {
        screens = NSScreen.screens
    }

    /// 选择全部时用主屏模拟构图，实际应用和推荐仍覆盖所有已连接的显示器。
    var screen: NSScreen? {
        screenID == "all" ? NSScreen.main : screens.first { ScreenHelper.screenIdentifier($0) == screenID }
    }

    /// 下载中的目标按物理屏幕标识核对，分辨率相同的显示器也不能互相替代。
    var selectedIDs: Set<String> {
        Set(screens.map { ScreenHelper.screenIdentifier($0) }.filter { screenID == "all" || $0 == screenID })
    }

    /// 与桌面合成器使用相同的像素口径，避免直接用 Retina 的逻辑点数选图。
    var pixelSizes: [CGSize] {
        screens.compactMap { screen in
            guard screenID == "all" || ScreenHelper.screenIdentifier(screen) == screenID else { return nil }
            return CGSize(width: screen.frame.width * screen.backingScaleFactor,
                          height: screen.frame.height * screen.backingScaleFactor)
        }
    }
}

/// 本地和在线详情共用的原图、桌面切换控件。
struct WallpaperPreviewMode: View {
    @Binding var desktop: Bool
    var video = false

    var body: some View {
        Picker("预览模式", selection: $desktop) {
            Text(video ? "视频" : "原图").tag(false)
            Text("桌面").tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .environment(\.colorScheme, .dark)
    }
}

/// 屏幕与适配方式保持可见，窄窗口通过图标菜单保留全部操作。
struct WallpaperDisplayControls: View {
    @Bindable var target: YunYuDisplayTarget
    @Binding var desktop: Bool
    let video: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                displays.labelsHidden().frame(width: 134)
                if !video { fits.labelsHidden().frame(width: 120) }
            }.fixedSize()
            Menu {
                displays
                if !video { fits }
            } label: {
                Label(target.screenID == "all" ? "所有屏幕" : target.screen?.localizedName ?? "已断开", systemImage: "display")
                    .lineLimit(1)
            }
            .labelStyle(.iconOnly).fixedSize()
            .help(target.screenID == "all" ? "所有屏幕" : target.screen?.localizedName ?? "已断开")
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: target.fitMode) { desktop = true }
        .onChange(of: target.screenID) { desktop = true }
    }

    private var displays: some View {
        Picker("显示器", selection: $target.screenID) {
            Text("所有屏幕").tag("all")
            ForEach(target.screens, id: \.self) { screen in
                let id = ScreenHelper.screenIdentifier(screen)
                let duplicate = target.screens.filter { $0.localizedName == screen.localizedName }.count > 1
                Text(duplicate ? "\(screen.localizedName) · \(id)" : screen.localizedName).tag(id)
            }
            if target.screenID != "all" && target.screen == nil { Text("已断开").tag(target.screenID) }
        }
    }

    private var fits: some View {
        Picker("适配模式", selection: $target.fitMode) {
            ForEach(FitMode.allCases, id: \.self) { mode in Text(mode.displayName).tag(mode) }
        }
    }
}

/// 在可用区域内完整显示目标屏幕。预留操作栏位置，避免工具栏遮挡模拟菜单栏和程序坞。
struct WallpaperPreviewStage<Content: View>: View {
    let desktop: Bool
    let screen: NSScreen?
    let insets: EdgeInsets
    @ViewBuilder let content: (CGSize) -> Content

    var body: some View {
        let size = screen?.frame.size ?? CGSize(width: 1440, height: 900)
        GeometryReader { proxy in
            let area = proxy.size
            let scale = min(area.width / max(1, size.width), area.height / max(1, size.height))
            let frame = desktop ? CGSize(width: size.width * scale, height: size.height * scale) : area
            Color.black
                .frame(width: max(1, frame.width), height: max(1, frame.height))
                .overlay { content(size) }
                .overlay {
                    if desktop {
                        DesktopChromePreview(notch: (screen?.safeAreaInsets.top ?? 0) > 0)
                            .allowsHitTesting(false)
                    }
                }
                .clipped()
                .clipShape(.rect(cornerRadius: desktop && insets.top > 0 ? 10 : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(desktop ? insets : EdgeInsets())
    }
}

/// 桌面装饰使用系统符号，只模拟占位，不读取用户的桌面图标或程序坞内容。
private struct DesktopChromePreview: View {
    let notch: Bool
    private let symbols = ["safari.fill", "message.fill", "envelope.fill", "photo.fill", "music.note", "gearshape.fill"]
    private let colors: [Color] = [.blue, .green, .cyan, .orange, .pink, .gray]

    var body: some View {
        GeometryReader { proxy in
            let unit = min(1.2, max(0.52, min(proxy.size.width / 800, proxy.size.height / 480)))
            VStack(spacing: 0) {
                HStack(spacing: 11 * unit) {
                    Image(systemName: "apple.logo")
                    if proxy.size.width > 160 { Text("访达").bold() }
                    if proxy.size.width > 355 { Text("文件"); Text("编辑"); Text("显示") }
                    Spacer()
                    if proxy.size.width > 160 { Image(systemName: "wifi"); Image(systemName: "battery.100percent") }
                    Text(Date.now, format: .dateTime.hour().minute())
                }
                .font(.system(size: 10 * unit)).foregroundStyle(.white)
                .padding(.horizontal, 12 * unit).frame(height: 21 * unit).background(.black.opacity(0.32))
                .overlay(alignment: .top) {
                    if notch {
                        UnevenRoundedRectangle(bottomLeadingRadius: 5, bottomTrailingRadius: 5)
                            .fill(.black).frame(width: proxy.size.width * 0.12, height: 19 * unit)
                    }
                }
                Spacer()
                HStack(spacing: 5 * unit) {
                    ForEach(Array(symbols.enumerated()), id: \.element) { index, symbol in
                        Image(systemName: symbol).font(.system(size: 12 * unit)).foregroundStyle(.white)
                            .frame(width: 25 * unit, height: 25 * unit)
                            .background(colors[index], in: .rect(cornerRadius: 6 * unit))
                    }
                }
                .padding(5 * unit).background(.white.opacity(0.38), in: .rect(cornerRadius: 10 * unit))
                .padding(.bottom, 5 * unit)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 用同一套裁切、居中和拼贴几何绘制本地图片与在线静态预览。
struct WallpaperPreviewImage: View {
    let image: NSImage
    let original: CGSize
    let mode: FitMode
    let screenSize: CGSize

    var body: some View {
        GeometryReader { proxy in
            let scale = max(0.001, proxy.size.width / max(1, screenSize.width))
            Group {
                switch mode {
                case .fill: Image(nsImage: image).resizable().scaledToFill()
                case .fit: Image(nsImage: image).resizable().scaledToFit()
                case .stretch: Image(nsImage: image).resizable()
                case .center:
                    Image(nsImage: image).resizable().frame(width: original.width * scale, height: original.height * scale)
                case .tile:
                    Canvas { canvas, size in
                        let rect = CGRect(x: (size.width - original.width * scale) / 2,
                                          y: (size.height - original.height * scale) / 2,
                                          width: original.width * scale, height: original.height * scale)
                        guard rect.width > 0, rect.height > 0 else { return }
                        let transform = CGAffineTransform(scaleX: rect.width / max(1, image.size.width),
                                                          y: rect.height / max(1, image.size.height))
                        canvas.translateBy(x: rect.minX, y: rect.minY)
                        canvas.concatenate(transform)
                        let visible = CGRect(origin: .zero, size: size).offsetBy(dx: -rect.minX, dy: -rect.minY)
                        canvas.fill(Path(visible.applying(transform.inverted())), with: .tiledImage(Image(nsImage: image)))
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}
