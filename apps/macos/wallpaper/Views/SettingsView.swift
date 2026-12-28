import AppKit // NSApp
import SwiftUI // SwiftUI 界面

// SettingsView：全局设置
struct SettingsView: View {
    @AppStorage("autoLaunchEnabled") private var autoLaunchEnabled = false // 开机自启
    @AppStorage("menuBarEnabled") private var menuBarEnabled = false // 菜单栏
    @AppStorage("dockIconHidden") private var dockIconHidden = false // Dock 图标隐藏
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true // 自动检查更新
    @AppStorage("updateFeedURL") private var updateFeedURL = AppBrand.updateFeedURL // 更新 JSON 地址
    @AppStorage("lastUpdateCheck") private var lastUpdateCheck = 0.0 // 上次检查时间
    @AppStorage("reduceVideoPower") private var reduceVideoPower = true // 低功耗
    @AppStorage("pauseVideoWhenLowPower") private var pauseVideoWhenLowPower = true // 低电/遮挡暂停
    @AppStorage("themeColorHex") private var themeColorHex = ThemeColor.defaultHex // 主题色
    @AppStorage("themeMode") private var themeMode = "system" // 主题模式
    @AppStorage("sidebarSelectionStyle") private var sidebarSelectionStyle = "custom" // 侧栏选中样式
    @State private var alertMessage: String? // 错误提示
    @State private var showingClearCacheConfirm = false // 清理确认弹窗
    @State private var showingCustomPicker = false // 自定义颜色
    @StateObject private var perfMonitor = PerformanceMonitor() // 性能监控
    @AppStorage("performanceMonitorEnabled") private var performanceMonitorEnabled = false // 性能监控开关
    @State private var isCheckingUpdate = false // 更新检查中
    @State private var isDownloadingUpdate = false // 下载中
    @State private var downloadProgress: Double = 0 // 下载进度
    @State private var updateAlert: UpdateAlertItem? // 更新提示
    @Environment(\.openWindow) private var openWindow

    var body: some View { // 主体
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    systemSection
                    appearanceSection
                    performanceSection
                    updateSection
                    aboutSection
                }
                .padding(24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .background(Color(nsColor: .windowBackgroundColor))
            .navigationTitle("设置")
        }
        .onAppear { // 进入时同步状态
            autoLaunchEnabled = AutoLaunchService.isEnabled() // 同步开机自启
            if performanceMonitorEnabled { perfMonitor.start() } // 按开关启动监控
        }
        .onDisappear {
            perfMonitor.stop()
        }
        .onChange(of: performanceMonitorEnabled) { _, newValue in
            if newValue {
                perfMonitor.start()
            } else {
                perfMonitor.stop()
            }
        }
        .alert("设置失败", isPresented: Binding( // 错误弹窗
            get: { alertMessage != nil }, // 是否显示
            set: { _ in alertMessage = nil } // 关闭清空
        )) {
            Button("好") { alertMessage = nil } // 确认
        } message: {
            Text(alertMessage ?? "") // 错误内容
        }
        .alert("确认清理缓存？", isPresented: $showingClearCacheConfirm) { // 清理确认
            Button("清理", role: .destructive) { // 确认清理
                ThumbnailCache.shared.clear()
                Task { await MediaThumbnailService.shared.cancelAll() }
                LogCenter.log("[设置] 已清理缩略图缓存") // 日志
            }
            Button("取消", role: .cancel) { } // 取消
        } message: {
            Text("将清空本地缩略图缓存。") // 提示
        }
        .alert(item: $updateAlert) { alert in
            if let release = alert.release {
                return Alert(
                    title: Text(alert.title),
                    message: Text(alert.message),
                    primaryButton: .default(Text(alert.primaryButton)) {
                        Task { await downloadUpdate(release) }
                    },
                    secondaryButton: .cancel(Text("取消"))
                )
            }
            return Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("好"))
            )
        }
    }

    // systemSection：保留开机自启与 Dock/菜单栏约束，控件统一使用原生设置行。
    private var systemSection: some View {
        SettingsSection(title: "系统") {
            SettingsGroup {
                settingsToggle("开机自启", isOn: Binding(get: { autoLaunchEnabled }, set: setAutoLaunch))
                SettingsDivider()
                settingsToggle("隐藏 Dock 图标", isOn: Binding(
                    get: { dockIconHidden },
                    set: { dockIconHidden = $0; if $0 { menuBarEnabled = true } }
                ))
                SettingsDivider()
                settingsToggle("显示菜单栏图标", isOn: Binding(
                    get: { menuBarEnabled },
                    set: { if !dockIconHidden || $0 { menuBarEnabled = $0 } }
                ))
                .disabled(dockIconHidden)
            }
        }
    }

    // appearanceSection：主题模式与主题色集中展示，避免胶囊与玻璃面板重复嵌套。
    private var appearanceSection: some View {
        SettingsSection(title: "外观") {
            SettingsGroup {
                SettingsRow(title: "主题模式") {
                    ThemeModeSelector(selection: $themeMode).frame(width: 210)
                }
                SettingsDivider()
                settingsToggle("侧栏选中使用主题色", isOn: Binding(
                    get: { sidebarSelectionStyle == "custom" },
                    set: { sidebarSelectionStyle = $0 ? "custom" : "system" }
                ))
                SettingsDivider()
                VStack(alignment: .leading, spacing: 12) {
                    Text("主题色")
                    LazyVGrid(columns: themeColumns, alignment: .leading, spacing: 10) {
                        ForEach(themePresets, id: \.self) { themeSwatch($0) }
                        Button { showingCustomPicker.toggle() } label: {
                            Image(systemName: "eyedropper")
                                .frame(width: 28, height: 28)
                                .background(.primary.opacity(0.04), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("自定义主题色")
                    }
                    .frame(maxWidth: 332, alignment: .leading)
                    if showingCustomPicker {
                        ColorPicker("自定义颜色", selection: themeColorBinding, supportsOpacity: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
    }

    // performanceSection：视频省电与可选监控共用分组，监控关闭时不显示旧采样值。
    private var performanceSection: some View {
        SettingsSection(title: "性能") {
            SettingsGroup {
                settingsToggle("低功耗模式", isOn: $reduceVideoPower)
                SettingsDivider()
                settingsToggle("低电量或遮挡时暂停视频", isOn: $pauseVideoWhenLowPower)
                SettingsDivider()
                SettingsRow(title: "缩略图缓存") {
                    Text(cacheSizeText).foregroundStyle(.secondary)
                    Button("清理") { showingClearCacheConfirm = true }.controlSize(.small)
                }
                SettingsDivider()
                settingsToggle("性能监控", isOn: $performanceMonitorEnabled)
                if performanceMonitorEnabled {
                    SettingsDivider()
                    SettingsRow(title: "CPU 占用") {
                        Text(String(format: "%.1f%%", perfMonitor.cpuUsage)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    SettingsDivider()
                    SettingsRow(title: "内存占用") {
                        Text(byteCount(perfMonitor.memoryBytes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    SettingsDivider()
                    SettingsRow(title: "进程 ID") {
                        Text("\(perfMonitor.pid)").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                SettingsDivider()
                SettingsRow(title: "监控与诊断") {
                    Button("打开") { openWindow(id: "diagnostics") }.controlSize(.small)
                }
            }
        }
    }

    // updateSection：常用检查操作直接展示，低频更新地址放入高级选项。
    private var updateSection: some View {
        SettingsSection(title: "更新") {
            SettingsGroup {
                SettingsRow(title: "当前版本") {
                    Text(UpdateService.currentVersionString()).foregroundStyle(.secondary)
                    Button(isCheckingUpdate ? "检查中…" : "检查更新") {
                        LogCenter.log("[更新] 手动检查更新")
                        Task { await checkForUpdates(showNoUpdateAlert: true) }
                    }
                    .disabled(isCheckingUpdate).controlSize(.small)
                }
                SettingsDivider()
                settingsToggle("自动检查更新", isOn: $autoCheckUpdates)
                if lastUpdateCheck > 0 {
                    SettingsDivider()
                    SettingsRow(title: "上次检查") { Text(lastCheckText).foregroundStyle(.secondary) }
                }
                if isDownloadingUpdate {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("下载进度 \(Int(downloadProgress * 100))%").font(.caption)
                        ProgressView(value: downloadProgress)
                    }
                    .padding(16)
                }
                SettingsDivider()
                DisclosureGroup("高级选项") {
                    TextField("更新 JSON 地址", text: $updateFeedURL).textFieldStyle(.roundedBorder)
                        .padding(.top, 10)
                }
                .padding(16)
            }
        }
    }

    // aboutSection：关于信息使用简洁文字，链接保持可发现，不再单独增加玻璃面板。
    private var aboutSection: some View {
        HStack {
            Text(AppBrand.displayName).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Link("GitHub", destination: AppBrand.repositoryURL).font(.caption)
        }
        .padding(.horizontal, 4)
    }

    // settingsToggle：共享设置行保留原开关绑定及辅助功能名称。
    private func settingsToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        SettingsRow(title: title) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func setAutoLaunch(_ enabled: Bool) { // 设置开机自启
        // ... (保持不变)
        do {
            try AutoLaunchService.setEnabled(enabled) // 调用系统 API
            autoLaunchEnabled = AutoLaunchService.isEnabled() // 读取真实状态
            LogCenter.log("[设置] 开机自启状态：\(autoLaunchEnabled)") // 日志
        } catch {
            alertMessage = "开机自启设置失败：\(error.localizedDescription)" // 提示错误
            autoLaunchEnabled = AutoLaunchService.isEnabled() // 回滚状态
            LogCenter.log("[设置] 开机自启失败：\(error.localizedDescription)", level: .error) // 日志
        }
    }

    private var themeColorBinding: Binding<Color> { // 主题色绑定
        // ... (保持不变)
        Binding( // 创建绑定
            get: { ThemeColor.color(from: themeColorHex) }, // 读取颜色
            set: { newColor in // 设置颜色
                themeColorHex = ThemeColor.hex(from: newColor) // 保存主题色
                LogCenter.log("[设置] 主题色更新：\(themeColorHex)") // 日志
            }
        )
    }

    private var cacheSizeText: String { // 缓存大小文本
        let bytes = ThumbnailCache.shared.estimatedSizeBytes() // 估算大小
        let formatter = ByteCountFormatter() // 格式化
        formatter.allowedUnits = [.useKB, .useMB, .useGB] // 单位
        formatter.countStyle = .file // 文件样式
        return formatter.string(fromByteCount: Int64(bytes)) // 返回
    }

    private func byteCount(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .memory
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private var lastCheckText: String {
        let date = Date(timeIntervalSince1970: lastUpdateCheck)
        return dateFormatter.string(from: date)
    }

    private var dateFormatter: DateFormatter { // 日期格式
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }

    // SwiftData 路径展示已移至监控与诊断页面

    @MainActor
    private func checkForUpdates(showNoUpdateAlert: Bool) async {
        guard let url = URL(string: updateFeedURL), !updateFeedURL.isEmpty else {
            updateAlert = UpdateAlertItem(
                title: "未配置更新地址",
                message: "请在设置中填写更新 JSON 地址。",
                primaryButton: "好",
                release: nil
            )
            return
        }
        isCheckingUpdate = true
        defer { isCheckingUpdate = false }
        do {
            let result = try await UpdateService.checkUpdates(from: url)
            lastUpdateCheck = Date().timeIntervalSince1970
            switch result {
            case .upToDate:
                if showNoUpdateAlert {
                    updateAlert = UpdateAlertItem(
                        title: "已是最新版本",
                        message: "当前已是最新版本。",
                        primaryButton: "好",
                        release: nil
                    )
                }
            case .updateAvailable(let release, let isMandatory):
                let mandatoryText = isMandatory ? "（需要更新）" : ""
                updateAlert = UpdateAlertItem(
                    title: "发现新版本 \(release.version) \(mandatoryText)",
                    message: release.notes.isEmpty ? "点击下载更新。" : release.notes,
                    primaryButton: "下载更新",
                    release: release
                )
            }
        } catch {
            updateAlert = UpdateAlertItem(
                title: "检查失败",
                message: error.localizedDescription,
                primaryButton: "好",
                release: nil
            )
        }
    }

    @MainActor
    private func downloadUpdate(_ release: UpdateService.UpdateRelease) async {
        guard !isDownloadingUpdate else { return }
        isDownloadingUpdate = true
        downloadProgress = 0
        defer { isDownloadingUpdate = false }
        LogCenter.log("[更新] 开始后台下载更新包")
        let result = await UpdateService.downloadUpdate(release) { value in
            downloadProgress = value
        }
        switch result {
        case .success(let fileURL):
            UpdateService.revealInFinder(fileURL)
            if NSApp.isActive {
                updateAlert = UpdateAlertItem(
                    title: "下载完成",
                    message: "已下载更新包，可在 Finder 中手动替换应用。\n目录：\(fileURL.deletingLastPathComponent().path)",
                    primaryButton: "好",
                    release: nil
                )
            } else {
                LogCenter.log("[更新] 下载完成，应用未前台显示，跳过弹窗提示")
            }
        case .failure(let error):
            updateAlert = UpdateAlertItem(
                title: "下载失败",
                message: error.localizedDescription,
                primaryButton: "好",
                release: nil
            )
        }
    }
}

// GlassSection：复用玻璃容器组件
struct GlassSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.headline)

            VStack(alignment: .leading, spacing: 12) {
                content
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glassPanel(cornerRadius: 16)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(.white.opacity(0.18), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.05), radius: 8, x: 0, y: 4)
    }
}

struct ThemeModeSelector: View {
    @Binding var selection: String

    private let options: [(String, String)] = [
        ("system", "系统"),
        ("light", "明亮"),
        ("dark", "暗黑"),
    ]

    var body: some View {
        Picker("主题模式", selection: $selection) {
            ForEach(options, id: \.0) { key, title in Text(title).tag(key) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
    }
}

private struct UpdateAlertItem: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let primaryButton: String
    let release: UpdateService.UpdateRelease?
}

extension SettingsView {
    private var themePresets: [String] { // 预设主题色
        [
            "#0A84FF", // 蓝
            "#34C759", // 绿
            "#FF9500", // 橙
            "#FF2D55", // 粉
            "#AF52DE", // 紫
            "#FFD60A", // 黄
            "#64D2FF", // 青
            "#A2845E", // 棕
        ]
    }

    private var themeColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 28, maximum: 28), spacing: 10)]
    }

    private func themeSwatch(_ hex: String) -> some View {
        let color = ThemeColor.color(from: hex)
        return Button {
            themeColorHex = hex
            LogCenter.log("[设置] 主题色更新：\(themeColorHex)")
        } label: {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 28, height: 28)
                if themeColorHex.uppercased() == hex.uppercased() {
                    Image(systemName: "checkmark")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .shadow(radius: 1)
                }
                Circle()
                    .stroke(Color.white.opacity(0.3), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }
}
