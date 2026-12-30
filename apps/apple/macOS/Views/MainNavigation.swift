import SwiftUI

/// 主窗口共用顶部导航，沿用旧布局键和原有取值，只切换发现页的展示密度。
enum MainLayout: String, CaseIterable, Identifiable {
    case standard
    case immersive = "compact"

    static let storageKey = "mainSidebarLayout"
    var id: Self { self }
    var title: String { self == .standard ? "标准模式" : "沉浸模式" }
    var alternate: Self { self == .standard ? .immersive : .standard }
    var switchTitle: String { "切换到\(alternate.title)" }
    var switchIcon: String { self == .standard ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left" }
}

/// 常用目的地固定在顶部，在线来源和桌面工具从同一个菜单进入。
enum MainDestination: String, CaseIterable, Identifiable {
    case discover = "发现", yunyu = "云屿图库", library = "我的壁纸", favorites = "收藏"
    case bing = "Bing 每日壁纸", pexels = "Pexels"
    case recent = "最近使用", rules = "自动切换", seasonalDecoration = "季节装饰"

    static let browsing: [Self] = [.discover, .yunyu, .library, .favorites]
    static let online: [Self] = [.bing, .pexels]
    static let desktop: [Self] = [.recent, .rules, .seasonalDecoration]

    var id: Self { self }
    var systemImage: String {
        switch self {
        case .discover: "safari"
        case .yunyu: "cloud.sun"
        case .library: "photo.on.rectangle.angled"
        case .favorites: "heart"
        case .bing: "globe.asia.australia"
        case .pexels: "camera"
        case .recent: "clock.arrow.circlepath"
        case .rules: "arrow.triangle.2.circlepath"
        case .seasonalDecoration: "leaf"
        }
    }
}

/// 页面只报告标题栏下方是否有壁纸，滚动时无需向主窗口传递连续的偏移量。
struct WallpaperBehindToolbar: PreferenceKey {
    static let defaultValue = false

    /// 普通页面不提供这个偏好，切换过去便自动恢复系统工具栏配色。
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// 使用原生窗口工具栏的居中位置。窄窗只缩短标签，页面和搜索框不会重建。
struct MainNavigation: View {
    @Binding var selection: MainDestination
    let compact: Bool
    var overWallpaper = false
    @AppStorage("sidebarSelectionStyle") private var selectionStyle = "custom"
    @AppStorage("themeColorHex") private var themeColor = ThemeColor.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hovered: MainDestination?
    @Namespace private var highlight

    private var inMenu: Bool { !MainDestination.browsing.contains(selection) }
    private var accent: Color? {
        selectionStyle == "custom" && themeColor != ThemeColor.system ? ThemeColor.color(from: themeColor) : nil
    }
    private var selectedColor: Color {
        if overWallpaper { return accent ?? .white }
        return accent?.opacity(0.15) ?? Color.primary.opacity(0.09)
    }

    /// 明亮主题色使用黑字，避免浅色选中背景与白字混在一起。
    private var selectedText: Color {
        guard overWallpaper else { return .primary }
        guard let color = NSColor(selectedColor).usingColorSpace(.sRGB) else { return .black }
        let brightness = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return brightness > 0.58 ? .black : .white
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(MainDestination.browsing) { page in
                let selected = page == selection
                Button { selection = page } label: {
                    segment(page, selected: selected)
                }
                .help(page.rawValue)
                .accessibilityLabel(page.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .onHover { inside in
                    if inside { hovered = page }
                    else if hovered == page { hovered = nil }
                }
            }
            Menu {
                Section("在线探索") { entries(MainDestination.online) }
                Section("桌面") { entries(MainDestination.desktop) }
                Divider()
                SettingsLink { Label("设置", systemImage: "gearshape") }
            } label: {
                if inMenu {
                    segment(selection, selected: true)
                } else {
                    Image(systemName: "ellipsis")
                        .frame(width: 32, height: 28)
                        .contentShape(.capsule)
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(inMenu ? selection.rawValue : "更多")
            .accessibilityLabel(inMenu ? "\(selection.rawValue)，更多" : "更多")
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("主导航")
        .foregroundStyle(overWallpaper ? Color.white : Color.secondary)
        .padding(4)
        .fixedSize()
        .background {
            if overWallpaper {
                Capsule().fill(.black.opacity(reduceTransparency ? 0.95 : 0.40))
                    .background(reduceTransparency ? AnyShapeStyle(Color.black) : AnyShapeStyle(.ultraThinMaterial), in: .capsule)
                    .overlay { Capsule().strokeBorder(.white.opacity(0.2), lineWidth: 0.75) }
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
    }

    /// 主标签和更多菜单中的当前页面使用一致的选中标记。
    private func segment(_ page: MainDestination, selected: Bool) -> some View {
        Group {
            if compact {
                Label(page.rawValue, systemImage: page.systemImage)
                    .labelStyle(.iconOnly)
                    .frame(width: 36)
            } else {
                Text(page.rawValue).padding(.horizontal, 15)
            }
        }
        .font(.system(size: 13, weight: selected ? .semibold : .medium))
        .foregroundStyle(selected ? selectedText : (overWallpaper ? Color.white : Color.secondary))
        .frame(height: 28)
        .background {
            if selected {
                Capsule().fill(selectedColor).matchedGeometryEffect(id: "active", in: highlight)
            } else if hovered == page {
                Capsule().fill(overWallpaper ? Color.white.opacity(0.14) : Color.primary.opacity(0.06))
            }
        }
        .contentShape(.capsule)
    }

    /// 菜单和顶部按钮共用同一选择状态，返回浏览页不需要额外的导航栈。
    private func entries(_ pages: [MainDestination]) -> some View {
        ForEach(pages) { page in
            Button(page.rawValue, systemImage: selection == page ? "checkmark" : page.systemImage) {
                selection = page
            }
        }
    }
}
