import AppKit // NSApp
import SwiftUI // SwiftUI 界面

/// 设置窗口内的五个分类。分类名称只用于导航，不参与偏好存储。
enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "通用"
    case appearance = "外观"
    case video = "视频与节能"
    case storage = "存储空间"
    case advanced = "高级"

    var id: Self { self }

    private var symbol: (name: String, color: Color) {
        switch self {
        case .general: ("gearshape.fill", .gray)
        case .appearance: ("circle.lefthalf.filled", .blue)
        case .video: ("leaf.fill", .green)
        case .storage: ("internaldrive.fill", .orange)
        case .advanced: ("slider.horizontal.3", .purple)
        }
    }

    var icon: some View {
        Image(systemName: symbol.name)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(symbol.color.gradient, in: .rect(cornerRadius: 6))
    }
}

/// 使用轻量选中底色，避免侧栏玻璃材质在窗口失焦时降低文字对比度。
private struct SettingsSidebar: View {
    @Binding var selection: SettingsPage
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarSelectionStyle") private var style = "custom"
    @AppStorage("themeColorHex") private var theme = ThemeColor.system
    @FocusState private var focus: SettingsPage?

    var body: some View {
        let highlight = style == "custom" ? ThemeColor.color(from: theme) : Color(nsColor: .controlAccentColor)
        List(SettingsPage.allCases) { page in
            let selected = page == selection
            Button {
                selection = page
                focus = page
            } label: {
                HStack(spacing: 10) {
                    page.icon
                    Text(page.rawValue)
                        .fontWeight(selected ? .semibold : .regular)
                        .foregroundStyle(scheme == .dark ? Color.white : Color.black)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .focusable()
            .focused($focus, equals: page)
            // 选中行已有整行高亮，避免再叠加按钮焦点框。Tab 移到其他行时仍保留焦点提示。
            .focusEffectDisabled(selected)
            .onKeyPress(.upArrow) { move(by: -1) }
            .onKeyPress(.downArrow) { move(by: 1) }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .listRowBackground(
                RoundedRectangle(cornerRadius: 9)
                    .fill(highlight.opacity(selected ? (scheme == .dark ? 0.32 : 0.15) : 0))
                    .padding(.horizontal, 6).padding(.vertical, 2)
            )
        }
        .listStyle(.sidebar)
    }

    /// 焦点更新可能晚于选中项。连续按键始终从已选分类移动，输入框仍自行处理方向键。
    private func move(by offset: Int) -> KeyPress.Result {
        let pages = SettingsPage.allCases
        guard let index = pages.firstIndex(of: selection) else { return .ignored }
        if pages.indices.contains(index + offset) {
            let next = pages[index + offset]
            selection = next
            focus = next
        }
        return .handled
    }
}

/// 独立设置窗口共享更新进度、提示和输入草稿，各分类按需加载自己的表单。
struct SettingsView: View {
    let catalog: YunYuCatalogConfiguration
    let manageMedia: () -> Void
    private let storageService: StorageService?
    @State private var selection: SettingsPage
    @State private var catalogDraft: String
    @AppStorage("autoLaunchEnabled") private var autoLaunchEnabled = false // 开机自启
    @AppStorage("menuBarEnabled") private var menuBarEnabled = false // 菜单栏
    @AppStorage("dockIconHidden") private var dockIconHidden = false // Dock 图标隐藏
    @AppStorage("autoCheckUpdates") private var autoCheckUpdates = true // 自动检查更新
    @AppStorage("updateFeedURL") private var updateFeedURL = AppBrand.updateFeedURL // 更新 JSON 地址
    @AppStorage("lastUpdateCheck") private var lastUpdateCheck = 0.0 // 上次检查时间
    @AppStorage("reduceVideoPower") private var reduceVideoPower = true // 低功耗
    @AppStorage("pauseVideoWhenLowPower") private var pauseVideoWhenLowPower = true // 低电/遮挡暂停
    @State private var alertMessage: String? // 错误提示
    @State private var showingClearCacheConfirm = false // 清理确认弹窗
    @State private var isCheckingUpdate = false // 更新检查中
    @State private var isDownloadingUpdate = false // 下载中
    @State private var downloadProgress: Double = 0 // 下载进度
    @State private var updateAlert: UpdateAlertItem? // 更新提示

    /// 默认进入通用页。独立检查可直接定位分类，并使用临时目录统计存储。
    init(catalog: YunYuCatalogConfiguration, page: SettingsPage = .general, storageService: StorageService? = nil,
         manageMedia: @escaping () -> Void) {
        self.catalog = catalog
        self.storageService = storageService
        self.manageMedia = manageMedia
        _selection = State(initialValue: page)
        _catalogDraft = State(initialValue: catalog.service.source)
    }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(selection: $selection)
                .frame(minWidth: 180)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(180)
        } detail: {
            Form {
                switch selection {
                case .general:
                    systemSection
                    updateSection
                case .appearance:
                    AppearanceSettingsView()
                case .video:
                    videoSection
                case .storage:
                    StorageSettingsSection(manageMedia: manageMedia, service: storageService)
                    memorySection
                case .advanced:
                    AdvancedSettingsView(catalog: catalog, draft: $catalogDraft, updateFeedURL: $updateFeedURL)
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .id(selection)
            .navigationTitle(selection.rawValue)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 600, idealWidth: 800, minHeight: 440, idealHeight: 560)
        .onAppear { autoLaunchEnabled = AutoLaunchService.isEnabled() }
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
            Text("将清空内存中的缩略图缓存。") // 提示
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

    /// 隐藏 Dock 时保留菜单栏入口，避免关闭主窗口后失去操作入口。
    private var systemSection: some View {
        Section("启动与常驻") {
            // 显式闭包避免 Swift 6.3.3 在 Release 构建中转换隔离方法引用时崩溃。
            Toggle("登录时打开", isOn: Binding(get: { autoLaunchEnabled }, set: { setAutoLaunch($0) }))
            Toggle("显示菜单栏图标", isOn: $menuBarEnabled)
                .disabled(dockIconHidden)
            Toggle("隐藏 Dock 图标", isOn: Binding(
                get: { dockIconHidden },
                set: { hidden in
                    if hidden { menuBarEnabled = true }
                    dockIconHidden = hidden
                }
            ))
        }
    }

    /// 两项节能策略分别保留原有的播放器回收和自动暂停偏好。
    private var videoSection: some View {
        Section("动态壁纸") {
            Toggle("低功耗模式", isOn: $reduceVideoPower)
            Toggle("低电量或遮挡时暂停视频", isOn: $pauseVideoWhenLowPower)
        }
    }

    /// 内存缩略图独立于磁盘用量，清理前仍需要确认。
    private var memorySection: some View {
        Section("内存") {
            LabeledContent("缩略图缓存") {
                Text(cacheSizeText).monospacedDigit().foregroundStyle(.secondary)
                Button("清理…") { showingClearCacheConfirm = true }
                    .disabled(ThumbnailCache.shared.estimatedSizeBytes() == 0)
            }
        }
    }

    /// 版本、项目链接和更新操作集中展示，切换分类时更新任务仍由窗口管理。
    private var updateSection: some View {
        Section("关于与更新") {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 48, height: 48)
                    .clipShape(.rect(cornerRadius: 11)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(AppBrand.displayName).font(.headline)
                    Text("版本 \(UpdateService.currentVersionString())")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(isCheckingUpdate ? "检查中…" : "检查更新") {
                    LogCenter.log("[更新] 手动检查更新")
                    Task { await checkForUpdates(showNoUpdateAlert: true) }
                }
                .disabled(isCheckingUpdate || isDownloadingUpdate)
            }
            Toggle("自动检查更新", isOn: $autoCheckUpdates)
            if lastUpdateCheck > 0 {
                LabeledContent("上次检查", value: lastCheckText)
            }
            if isDownloadingUpdate {
                ProgressView(value: downloadProgress) {
                    Text("下载进度 \(Int(downloadProgress * 100))%")
                }
            }
            LabeledContent("项目主页") {
                Link("GitHub", destination: AppBrand.repositoryURL)
            }
        }
    }

    private func setAutoLaunch(_ enabled: Bool) { // 设置开机自启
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

    private var cacheSizeText: String { // 缓存大小文本
        let bytes = ThumbnailCache.shared.estimatedSizeBytes() // 估算大小
        guard bytes > 0 else { return "0 KB" }
        let formatter = ByteCountFormatter() // 格式化
        formatter.allowedUnits = [.useKB, .useMB, .useGB] // 单位
        formatter.countStyle = .file // 文件样式
        return formatter.string(fromByteCount: Int64(bytes)) // 返回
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
                updateAlert = .available(release, isMandatory: isMandatory)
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

/// 高级设置只在当前分类显示时采样，离开后立即停掉定时器。
private struct AdvancedSettingsView: View {
    let catalog: YunYuCatalogConfiguration
    @Binding var draft: String
    @Binding var updateFeedURL: String
    @AppStorage("performanceMonitorEnabled") private var monitorEnabled = false
    @StateObject private var monitor = PerformanceMonitor()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Section("服务地址") {
            DisclosureGroup("云屿图库") {
                YunYuCatalogSettingsSection(configuration: catalog, draft: $draft)
            }
            DisclosureGroup("更新地址") {
                TextField("更新 JSON 地址", text: $updateFeedURL)
                    .labelsHidden().textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                    .disableAutocorrection(true)
            }
        }
        Section("性能与诊断") {
            Toggle("性能监控", isOn: $monitorEnabled)
            if monitorEnabled {
                LabeledContent("CPU 占用", value: String(format: "%.1f%%", monitor.cpuUsage))
                LabeledContent("内存占用", value: byteCount(monitor.memoryBytes))
                LabeledContent("进程 ID", value: String(monitor.pid))
            }
            LabeledContent("监控与诊断") {
                Button("打开") { openWindow(id: "diagnostics") }
            }
        }
        .monospacedDigit()
        .onChange(of: monitorEnabled, initial: true) {
            if monitorEnabled { monitor.start() } else { monitor.stop() }
        }
        .onDisappear { monitor.stop() }
    }

    /// 使用内存单位展示当前进程的驻留占用。
    private func byteCount(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .memory
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
