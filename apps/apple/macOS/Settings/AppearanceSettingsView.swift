import SwiftUI

/// 外观设置沿用旧的主题与选中样式偏好，变化后由应用场景即时更新窗口。
struct AppearanceSettingsView: View {
    @AppStorage("themeMode") private var mode = "system"
    @AppStorage("themeColorHex") private var colorHex = ThemeColor.system
    @AppStorage(MainSidebarLayout.storageKey) private var layout: MainSidebarLayout = .standard
    @AppStorage("sidebarSelectionStyle") private var sidebarStyle = "custom"

    private let presets = [
        ("蓝色", "#0A84FF"), ("紫色", "#AF52DE"), ("粉色", "#FF2D55"), ("橙色", "#FF9500"),
        ("黄色", "#FFD60A"), ("绿色", "#34C759"), ("青色", "#64D2FF"), ("棕色", "#A2845E")
    ]
    private var currentColor: Color { ThemeColor.color(from: colorHex) }
    private var colorName: String {
        if colorHex == ThemeColor.system { return "跟随系统" }
        return presets.first { $0.1 == colorHex.uppercased() }?.0 ?? "自定义"
    }

    var body: some View {
        Section("窗口外观") {
            HStack(spacing: 16) {
                ForEach(WindowAppearance.allCases) { option in
                    previewButton(option.title, selected: mode == option.rawValue) {
                        mode = option.rawValue
                    } thumbnail: {
                        AppearanceThumbnail(option: option)
                    }
                }
            }
            .padding(.horizontal, 4).padding(.vertical, 6)
            HStack(spacing: 16) {
                Text("主窗口布局").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(MainSidebarLayout.allCases) { option in
                    previewButton(option.title, selected: layout == option) {
                        layout = option
                    } thumbnail: {
                        LayoutThumbnail(mode: option)
                    }
                }
            }
            .padding(.horizontal, 4).padding(.vertical, 6)
        }
        Section("主题色") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(colorName)
                    Spacer()
                    Button("恢复系统颜色") { colorHex = ThemeColor.system }
                        .disabled(colorHex == ThemeColor.system)
                }
                HStack(spacing: 10) {
                    // 窄窗压缩色板间距，保留最右侧原生取色器的完整宽度。
                    HStack(spacing: 4) {
                        swatch("跟随系统", value: ThemeColor.system)
                        ForEach(presets, id: \.1) { name, value in
                            swatch(name, value: value)
                        }
                    }
                    .frame(maxWidth: 317, alignment: .leading)
                    ColorPicker("自定义颜色", selection: Binding(get: { currentColor }, set: {
                        colorHex = ThemeColor.hex(from: $0)
                    }), supportsOpacity: true)
                    .labelsHidden().fixedSize().help("自定义颜色")
                }
            }
            .padding(.vertical, 2)
            Toggle("侧栏选中使用主题色", isOn: Binding(
                get: { sidebarStyle == "custom" },
                set: { sidebarStyle = $0 ? "custom" : "system" }
            ))
        }
    }

    /// 两组预览共享选中轮廓，切换布局不会修改窗口明暗或主题色。
    private func previewButton<Thumbnail: View>(_ title: String, selected: Bool, action: @escaping () -> Void,
                                                @ViewBuilder thumbnail: () -> Thumbnail) -> some View {
        Button(action: action) {
            VStack(spacing: 9) {
                thumbnail()
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 11)
                                .stroke(.tint, lineWidth: 2.5).padding(-3)
                        }
                    }
                Text(title).fontWeight(selected ? .semibold : .regular)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled(selected)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 多彩色环代表系统强调色，固定色使用勾选符号区分当前选择。
    private func swatch(_ name: String, value: String) -> some View {
        let selected = value.uppercased() == colorHex.uppercased()
        let color = ThemeColor.color(from: value)
        return Button {
            colorHex = value
        } label: {
            ZStack {
                if value == ThemeColor.system {
                    Circle().fill(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .blue, .purple, .pink], center: .center))
                } else {
                    Circle().fill(color)
                }
                if selected {
                    Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white).shadow(radius: 1)
                    Circle().stroke(color, lineWidth: 2).padding(-3)
                }
            }
            .frame(width: 23, height: 23).frame(width: 29, height: 29)
        }
        .buttonStyle(.plain).frame(maxWidth: .infinity)
        .help(name).accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 同一幅本地风景上对照整列图文与悬浮导航，不读取用户壁纸或创建额外窗口。
private struct LayoutThumbnail: View {
    let mode: MainSidebarLayout

    var body: some View {
        DiscoveryLandscape(palette: .sunset)
            .aspectRatio(2.1, contentMode: .fit)
            .overlay(alignment: .leading) {
                if mode == .standard {
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(.tint).frame(height: 5)
                        ForEach(0..<3) { _ in
                            Capsule().fill(.secondary.opacity(0.48)).frame(width: 14, height: 3)
                        }
                    }
                    .padding(.horizontal, 5)
                    .frame(width: 30)
                    .frame(maxHeight: .infinity)
                    .background(.thickMaterial)
                } else {
                    VStack(spacing: 3) {
                        Circle().fill(.tint).frame(width: 6, height: 6)
                        ForEach(0..<3) { _ in
                            Circle().fill(.primary.opacity(0.7)).frame(width: 3, height: 3)
                        }
                    }
                    .padding(.horizontal, 3).padding(.vertical, 5)
                    .background(.regularMaterial, in: .capsule)
                    .padding(.leading, 5)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
    }
}

/// 预览顺序独立于持久化值，跟随系统仍使用原先的 system。
private enum WindowAppearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: Self { self }
    var title: String {
        switch self {
        case .light: "浅色"
        case .dark: "深色"
        case .system: "跟随系统"
        }
    }
}

/// 使用发现页的本地风景模拟同一张壁纸上的窗口，无需读取真实桌面或加载用户文件。
private struct AppearanceThumbnail: View {
    let option: WindowAppearance

    var body: some View {
        DiscoveryLandscape(palette: .ocean)
            .aspectRatio(1.7, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width * 0.72
                    let height = proxy.size.height * 0.65
                    miniature(dark: option == .dark)
                        .overlay {
                            if option == .system {
                                miniature(dark: true)
                                    .mask(alignment: .trailing) { Rectangle().frame(width: width / 2) }
                            }
                        }
                        .frame(width: width, height: height)
                        .clipShape(.rect(cornerRadius: 5))
                        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
    }

    /// 在独立明暗环境中绘制缩略窗口，切换应用外观时保留三种示例的对比。
    private func miniature(dark: Bool) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 2) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { color in
                        Circle().fill(color).frame(width: 3, height: 3)
                    }
                }
                Capsule().fill(.tint).frame(height: 4)
                Capsule().fill(.secondary.opacity(0.3)).frame(height: 3)
                Spacer(minLength: 0)
            }
            .padding(5).frame(width: 26)
            .background(dark ? Color(white: 0.21) : Color(white: 0.91))
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(.secondary.opacity(0.6)).frame(height: 4)
                Capsule().fill(.secondary.opacity(0.25)).frame(height: 3)
                Capsule().fill(.secondary.opacity(0.25)).frame(height: 3)
            }
            .padding(.horizontal, 8)
        }
        .background(dark ? Color(white: 0.14) : .white)
        .environment(\.colorScheme, dark ? .dark : .light)
    }
}
