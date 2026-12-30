import AppKit
import SwiftUI

/// 内容区内的悬浮导航。所有页面复用主窗口的选择、桌面目标和预览入口。
struct ImmersiveNavigation: View {
    private static let width: CGFloat = 56
    private static let margin: CGFloat = 14
    static let clearance = width + margin + 2

    @Binding var selection: ContentView.SidebarSection
    let items: [MediaItem]
    let target: YunYuDisplayTarget
    let accent: Color
    let openDesktop: (MediaItem?) -> Void
    let showStandard: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Namespace private var highlight
    @State private var fullScreen = false
    @State private var sheetPresented = false
    @State private var pointerInside = false
    @State private var revealed = false
    @FocusState private var focused: Bool

    private var hidden: Bool { fullScreen && !voiceOver && !revealed && !focused }

    var body: some View {
        GeometryReader { proxy in
            let height = max(1, proxy.size.height - 24)
            // 预留上下内边距、分隔线和一台显示器的位置，更多屏幕可在列表内滚动。
            let rowCount = ContentView.SidebarSection.browsing.count + ContentView.SidebarSection.online.count
                + ContentView.SidebarSection.desktop.count + 2
            let dividerPadding: CGFloat = height < 450 ? 2 : 5
            let reserved: CGFloat = 16 + 32 + 11 + 3 * (1 + dividerPadding * 2)
            let rowHeight = min(41, max(28, floor((height - reserved) / CGFloat(rowCount))))
            ZStack(alignment: .leading) {
                if hidden {
                    Button { revealed = true } label: {
                        Capsule().fill(.secondary.opacity(0.4))
                            .frame(width: 3, height: 34)
                            .frame(width: 12, height: proxy.size.height)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel("显示悬浮导航")
                    .buttonStyle(.plain)
                    .onHover { if $0 { revealed = true } }
                } else {
                    panel(rowHeight: rowHeight, dividerPadding: dividerPadding)
                        .frame(maxHeight: height)
                        .padding(.leading, Self.margin)
                        .transition(reduceMotion ? .identity : .move(edge: .leading).combined(with: .opacity))
                }
            }
            .frame(width: hidden ? 12 : Self.clearance, height: proxy.size.height, alignment: .leading)
            .contentShape(.rect)
            .onHover { pointerInside = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hidden)
        }
        .frame(width: Self.clearance)
        .opacity(sheetPresented ? 0 : 1)
        .allowsHitTesting(!sheetPresented)
        .accessibilityHidden(sheetPresented)
        .task(id: fullScreen && revealed && !pointerInside) {
            guard fullScreen && revealed && !pointerInside else { return }
            do { try await Task.sleep(for: .milliseconds(550)) } catch { return }
            revealed = false
        }
        .onAppear {
            let window = WindowManager.mainWindow()
            fullScreen = window?.styleMask.contains(.fullScreen) == true
            sheetPresented = window?.attachedSheet != nil
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            guard isMainWindow(note) else { return }
            fullScreen = true
            revealed = pointerInside
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard isMainWindow(note) else { return }
            fullScreen = false
            revealed = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { note in
            if isMainWindow(note) { sheetPresented = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { note in
            if isMainWindow(note) { sheetPresented = false }
        }
    }

    /// 只响应已注册主窗口的事件，独立设置和诊断窗口不会意外隐藏导航。
    private func isMainWindow(_ note: Notification) -> Bool {
        guard let window = note.object as? NSWindow else { return false }
        return window === WindowManager.mainWindow()
    }

    /// 常规高度下按内容居中。多屏或低矮窗口放不下时，仅上方的导航列表滚动。
    private func panel(rowHeight: CGFloat, dividerPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                destinations(rowHeight: rowHeight, dividerPadding: dividerPadding).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    destinations(rowHeight: rowHeight, dividerPadding: dividerPadding)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
            }
            separator(padding: dividerPadding)
            SettingsLink {
                NavigationIcon(title: "设置", symbol: "gearshape", height: rowHeight)
            }
            Button(action: showStandard) {
                NavigationIcon(title: "切换到标准模式", symbol: "sidebar.left", height: rowHeight)
            }
        }
        .buttonStyle(.plain)
        .focusSection()
        .focused($focused)
        .padding(.vertical, 8)
        .frame(width: Self.width)
        .background {
            let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
                    .overlay { shape.strokeBorder(.primary.opacity(0.14)) }
            } else {
                shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.48))
                    .glassEffect(.regular, in: shape)
                    .overlay { shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.75) }
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
            }
        }
        .overlayPreferenceValue(NavigationHint.self) { hint in
            if let hint {
                GeometryReader { proxy in
                    Text(hint.title)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 11).padding(.vertical, 6)
                        .background(.regularMaterial, in: .capsule)
                        .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                        .fixedSize()
                        .frame(height: 30)
                        .offset(x: Self.width + 9, y: proxy[hint.bounds].midY - 15)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    /// 低矮窗口先缩小分隔线两侧留白，保持每个按钮有足够的点击范围。
    private func separator(padding: CGFloat) -> some View {
        Divider().frame(width: 26).padding(.vertical, padding)
    }

    /// 图标顺序与标准侧栏相同，切换模式不改变页面含义。
    private func destinations(rowHeight: CGFloat, dividerPadding: CGFloat) -> some View {
        VStack(spacing: 0) {
            buttons(ContentView.SidebarSection.browsing, height: rowHeight)
            separator(padding: dividerPadding)
            buttons(ContentView.SidebarSection.online, height: rowHeight)
            separator(padding: dividerPadding)
            buttons(ContentView.SidebarSection.desktop, height: rowHeight)
            DesktopSidebar(items: items, target: target, floating: true, open: openDesktop)
        }
        .frame(width: Self.width)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selection)
    }

    /// 根据自定义颜色的明度选黑白图标，让浅黄、白色等主题也有清楚的选中标记。
    private var selectedForeground: Color {
        guard let color = NSColor(accent).usingColorSpace(.sRGB) else { return .white }
        let lightness = 0.299 * color.redComponent + 0.587 * color.greenComponent + 0.114 * color.blueComponent
        return lightness > 0.58 ? .black : .white
    }

    /// 共享选中底色的位置动画，不给每一行附加背景或边框。
    private func buttons(_ sections: [ContentView.SidebarSection], height: CGFloat) -> some View {
        ForEach(sections) { section in
            let selected = selection == section
            Button {
                selection = section
            } label: {
                NavigationIcon(title: section.rawValue, symbol: section.systemImage, height: height, selected: selected)
                    .foregroundStyle(selected ? selectedForeground : Color.primary)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(accent.gradient)
                                .padding(.vertical, 1)
                                .matchedGeometryEffect(id: "selection", in: highlight)
                        }
                    }
            }
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }
}

/// 浮层统一显示悬停提示，避免短窗口中滚动容器把右侧文字裁掉。
private struct NavigationHint: PreferenceKey {
    /// 记录标签内容和对应按钮的布局位置。
    struct Item {
        let title: String
        let bounds: Anchor<CGRect>
    }

    static let defaultValue: Item? = nil

    /// 保留当前指针所在图标的锚点。
    static func reduce(value: inout Item?, nextValue: () -> Item?) {
        value = nextValue() ?? value
    }
}

/// 图标提供可读名称和统一点击范围，降低动态效果时只改变底色。
private struct NavigationIcon: View {
    let title: String
    let symbol: String
    let height: CGFloat
    var selected = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Label(title, systemImage: symbol)
            .labelStyle(.iconOnly)
            .font(.system(size: 17, weight: selected ? .semibold : .regular))
            .scaleEffect(hovered && !reduceMotion ? 1.09 : 1)
            .frame(width: 40, height: height)
            .background(.primary.opacity(hovered && !selected ? 0.09 : 0), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .anchorPreference(key: NavigationHint.self, value: .bounds) {
                hovered ? NavigationHint.Item(title: title, bounds: $0) : nil
            }
    }
}
