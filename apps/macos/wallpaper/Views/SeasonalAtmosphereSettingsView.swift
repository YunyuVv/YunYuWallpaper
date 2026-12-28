import SwiftUI // 原生设置和四季图片预览

// SeasonalAtmosphereSettingsView：左侧“季节装饰”独立页面，提供总开关、自动切换、手动选择和预览。
struct SeasonalAtmosphereSettingsView: View {
    @AppStorage(SeasonalAtmospherePreferences.enabledKey) private var isEnabled = false
    @AppStorage(SeasonalAtmospherePreferences.seasonKey) private var seasonRaw = WindowDecorationSeason.automatic.rawValue
    @State private var service = SeasonalAtmosphereService.shared
    @State private var desktop = DesktopAtmosphereService.shared
    @State private var wallpaper = CurrentWallpaperStore.shared
    @AppStorage(SeasonalAtmosphereMode.preferenceKey) private var modeRaw = SeasonalAtmosphereMode.desktop.rawValue
    @AppStorage(DesktopAtmosphereIntensity.preferenceKey) private var intensityRaw = DesktopAtmosphereIntensity.subtle.rawValue
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.defaultHex

    private var mode: SeasonalAtmosphereMode { SeasonalAtmosphereMode(rawValue: modeRaw) ?? .desktop }
    private var intensity: DesktopAtmosphereIntensity { DesktopAtmosphereIntensity(rawValue: intensityRaw) ?? .subtle }

    private var selection: WindowDecorationSeason {
        WindowDecorationSeason(rawValue: seasonRaw) ?? .automatic // 非法旧值按自动模式展示
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                SettingsSection(title: "季节氛围") {
                    settingsControls
                }

                SettingsSection(title: "季节") {
                    ViewThatFits(in: .horizontal) {
                        seasonGrid(columns: 4).frame(minWidth: 520)
                        seasonGrid(columns: 2)
                    }
                }

                SettingsSection(title: "预览") {
                    if mode == .desktop {
                        DesktopAtmospherePreview(season: service.currentSeason, intensity: intensity)
                    } else {
                        WindowDecorationPreview(season: service.currentSeason)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .scrollIndicators(.hidden)
        .navigationTitle("季节装饰")
        .onAppear { service.refreshSettings() }
        .onChange(of: isEnabled) { service.refreshSettings() }
        .onChange(of: seasonRaw) { service.refreshSettings() }
        .onChange(of: modeRaw) { service.refreshSettings() }
        .onChange(of: intensityRaw) { service.refreshSettings() }
    }

    // settingsControls：设置项共用一个轻量背景，统一控件位置，不叠加玻璃材质。
    private var settingsControls: some View {
        SettingsGroup {
            settingRow("开启季节氛围") {
                Toggle("开启季节氛围", isOn: $isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Divider().padding(.horizontal, 16)

            settingRow("表现方式") {
                Picker("表现方式", selection: $modeRaw) {
                    ForEach(SeasonalAtmosphereMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
            }
            Divider().padding(.horizontal, 16)

            settingRow("跟随季节") {
                Toggle("跟随季节", isOn: automaticBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            if mode == .desktop {
                Divider().padding(.horizontal, 16)
                settingRow("氛围强度") {
                    Picker("氛围强度", selection: $intensityRaw) {
                        ForEach(DesktopAtmosphereIntensity.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 160)
                }
                if isEnabled && wallpaper.currentType == "video" {
                    Text("桌面氛围适用于图片壁纸")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }
                if isEnabled && desktop.isUpdating {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在更新桌面氛围").font(.caption)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
                if isEnabled, let error = desktop.lastError {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }

            if isEnabled && mode == .window && !service.hasAccessibilityPermission {
                HStack {
                    Text("需要辅助功能权限以跟随当前窗口")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("授权辅助功能", action: service.requestAccessibilityPermission)
                        .buttonStyle(.bordered)
                }
                .padding(16)
            }
        }
    }

    // settingRow：统一标签和右侧控件的对齐及行高，移除开关外围重复的玻璃胶囊。
    private func settingRow<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        SettingsRow(title: title) { control() }
    }

    // seasonGrid：宽页面固定四列、窄页面两列，四个选项铺满宽度，不产生额外空列。
    private func seasonGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            ForEach(WindowDecorationSeason.seasons) { season in
                SeasonDecorationButton(season: season, mode: mode, isSelected: service.currentSeason == season, selectionColor: ThemeColor.color(from: themeColorHex)) {
                    seasonRaw = season.rawValue
                }
            }
        }
    }

    // automaticBinding：关闭自动时保留当前实际季节，开启后交由服务按本地月份解析。
    private var automaticBinding: Binding<Bool> {
        Binding(
            get: { selection == .automatic },
            set: { seasonRaw = $0 ? WindowDecorationSeason.automatic.rawValue : service.currentSeason.rawValue }
        )
    }
}

// SeasonDecorationButton：四季选择卡片复用缓存图片，仅显示季节和装饰名。
private struct SeasonDecorationButton: View {
    let season: WindowDecorationSeason
    let mode: SeasonalAtmosphereMode
    let isSelected: Bool
    let selectionColor: Color
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 8) {
                Group {
                    if mode == .desktop {
                        Image(systemName: season.symbol).symbolRenderingMode(.monochrome).font(.system(size: 30, weight: .light))
                            .foregroundStyle(tint.opacity(0.85)).frame(height: 60)
                    } else {
                        Image(nsImage: WindowDecorationArtwork.image(for: season)).resizable().scaledToFit().frame(height: 60)
                    }
                }
                .accessibilityHidden(true)
                Text(mode == .desktop ? season.desktopTitle : season.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(isSelected ? selectionColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(isSelected ? selectionColor.opacity(0.8) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var tint: Color {
        switch season {
        case .spring: .pink
        case .summer: .green
        case .autumn: .orange
        case .winter: .cyan
        case .automatic: .secondary
        }
    }
}

// WindowDecorationPreview：在简洁的示意窗口外缘展示当前装饰，沿用实际内容保护和贴边布局。
private struct WindowDecorationPreview: View {
    let season: WindowDecorationSeason

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(.red.opacity(0.75)).frame(width: 9, height: 9)
                    Circle().fill(.yellow.opacity(0.75)).frame(width: 9, height: 9)
                    Circle().fill(.green.opacity(0.75)).frame(width: 9, height: 9)
                    Spacer()
                    Image(systemName: "magnifyingglass")
                    Image(systemName: "ellipsis")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(14)
                Divider()
                Spacer()
                Image(systemName: "macwindow")
                    .font(.title)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .frame(height: 190)
            .background(.background, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.primary.opacity(0.1), lineWidth: 1))
            .padding(.top, 43)
            .padding(.trailing, 55)

            ClippedDecorationPreview(season: season)
                .frame(width: WindowScarfLayout.imageSize.width, height: WindowScarfLayout.imageSize.height)
        }
        .frame(maxWidth: 540)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("\(season.title)窗口装饰预览")
    }
}

// ClippedDecorationPreview：配置页使用与真实窗口相同的装饰绘制视图，保护区保持透明。
private struct ClippedDecorationPreview: NSViewRepresentable {
    let season: WindowDecorationSeason

    // makeNSView：创建只绘制静态图片的预览视图。
    func makeNSView(context: Context) -> WindowScarfView {
        let view = WindowScarfView(frame: CGRect(origin: .zero, size: WindowScarfLayout.imageSize))
        configure(view)
        return view
    }

    // updateNSView：季节切换时只更新图片，复用预览视图。
    func updateNSView(_ view: WindowScarfView, context: Context) {
        configure(view)
    }

    // configure：按实际右侧外缘和 1 点保护间距裁剪，避免预览误示按钮被遮挡。
    private func configure(_ view: WindowScarfView) {
        view.season = season
        view.placement = WindowScarfPlacement(
            frame: CGRect(origin: .zero, size: WindowScarfLayout.imageSize),
            side: .right,
            protectedRect: CGRect(x: -400, y: -400, width: 514, height: 538),
            visibleRect: CGRect(origin: .zero, size: WindowScarfLayout.imageSize)
        )
    }
}
