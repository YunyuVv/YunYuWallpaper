import SwiftUI // SwiftUI 界面
import SwiftData // SwiftData 数据

// RulesView：规则列表（用于中间栏）
struct RulesView: View {
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Query(sort: \Rule.priority, order: .reverse) private var rules: [Rule] // 规则列表

    @Binding var selectedRuleID: UUID? // 选中规则 ID

    @State private var showingCreate = false // 显示新建弹窗
    @State private var newRuleName = "" // 新规则名称
    @State private var newRuleInterval = 60 // 新规则间隔
    @State private var newRuleScope: RuleScope = .global // 新规则范围
    @State private var newRuleEnabled = true // 新规则启用

    var body: some View {
        List(selection: $selectedRuleID) {
            ForEach(rules) { rule in
                RuleListRow(rule: rule)
                    .tag(rule.id)
            }
            .onDelete(perform: deleteRules)
        }
        .scrollContentBackground(.hidden)
        .background(Color.clear)
        .toolbar {
            Button {
                newRuleName = ""
                newRuleInterval = 60
                newRuleScope = .global
                newRuleEnabled = true
                showingCreate = true
            } label: {
                Label("新建规则", systemImage: "plus")
            }
        }
        .sheet(isPresented: $showingCreate) {
            NewRuleSheet(
                name: $newRuleName,
                intervalMinutes: $newRuleInterval,
                scope: $newRuleScope,
                enabled: $newRuleEnabled
            ) {
                let rule = Rule(
                    name: newRuleName.isEmpty ? "新规则" : newRuleName,
                    scope: newRuleScope,
                    enabled: newRuleEnabled,
                    intervalMinutes: newRuleInterval
                )
                modelContext.insert(rule)
                selectedRuleID = rule.id
                showingCreate = false
            } onCancel: {
                showingCreate = false
            }
            .frame(minWidth: 420, minHeight: 320)
        }
    }

    private func deleteRules(offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(rules[index])
        }
    }
}

// RuleListRow：规则列表行
struct RuleListRow: View {
    @Bindable var rule: Rule

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.name ?? "未命名规则")
                    .font(.headline)
                    .lineLimit(2)
                Text(rule.enabled ? "已启用" : "已停用")
                    .font(.caption)
                    .foregroundStyle(rule.enabled ? .secondary : .secondary)
            }
            // 让开关参与排版，窄列下优先让规则名称换行，避免两者互相遮挡。
            Spacer(minLength: 0)
            Toggle("启用", isOn: $rule.enabled)
                .toggleStyle(.switch)
                .fixedSize()
        }
        .padding(.vertical, 4)
    }
}

// RuleSummaryView：规则摘要（保留可复用）
struct RuleSummaryView: View {
    @Bindable var rule: Rule

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(rule.name ?? "未命名规则").font(.title2)
            Text("范围：\(rule.scope == .global ? "全局" : "单屏")")
            Text("切换间隔：\(rule.intervalMinutes ?? 60) 分钟")
            Text("随机策略：\(rule.randomStrategyRaw)")
            Text("视频比例：\(Int(rule.mediaMixRatio * 100))%")
            Spacer()
        }
        .padding()
    }
}

// RuleDetailView：规则详细配置
struct RuleDetailView: View {
    @Bindable var rule: Rule

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("基础")
                VStack(spacing: 12) {
                    TextField("规则名称", text: nameBinding)
                        .textFieldStyle(.roundedBorder)
                    HStack(spacing: 12) {
                        Text("启用规则")
                        Spacer(minLength: 12)
                        Toggle("", isOn: $rule.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }
                    .glassCapsuleBackground()
                    row("切换间隔") {
                        HStack(spacing: 10) {
                            Stepper("\(rule.intervalMinutes ?? 60) 分钟", value: intervalBinding, in: 1...1440, step: 1)
                            TextField("分钟", value: intervalBinding, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 72, height: 26)
                        }
                    }
                }
                .padding(12)
                .glassPanel(cornerRadius: 14)

                sectionHeader("范围")
                VStack(spacing: 12) {
                    row("范围") {
                        Picker("", selection: $rule.scopeRaw) {
                            Text("全局").tag(RuleScope.global.rawValue)
                            Text("单屏").tag(RuleScope.screen.rawValue)
                        }
                        .pickerStyle(.segmented)
                    }
                    if rule.scope == .screen {
                        row("屏幕") {
                            Picker("", selection: Binding(
                                get: { rule.screenID ?? "" },
                                set: { rule.screenID = $0.isEmpty ? nil : $0 }
                            )) {
                                ForEach(ScreenHelper.screenOptions()) { option in
                                    Text(option.title).tag(option.id)
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .glassPanel(cornerRadius: 14)

                // 旧规则沿用原有素材范围，只显示来源，不再提供相册选择或改写关联。
                if let source = rule.album {
                    row("素材来源") {
                        Text(source.name).lineLimit(1).truncationMode(.middle)
                    }
                    .padding(12)
                    .glassPanel(cornerRadius: 14)
                }

                sectionHeader("策略")
                VStack(spacing: 12) {
                    row("随机策略") {
                        Picker("", selection: $rule.randomStrategyRaw) {
                            Text("均匀").tag(RandomStrategy.uniform.rawValue)
                            Text("权重").tag(RandomStrategy.weighted.rawValue)
                            Text("避免近期重复").tag(RandomStrategy.avoidRecent.rawValue)
                        }
                        .pickerStyle(.segmented)
                    }
                    row("视频比例") {
                        HStack(spacing: 10) {
                            Slider(value: $rule.mediaMixRatio, in: 0...1, step: 0.1)
                            Text(String(format: "%.0f%%", rule.mediaMixRatio * 100))
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                }
                .padding(12)
                .glassPanel(cornerRadius: 14)
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .background(Color.clear)
    }
}

// NewRuleSheet：新建规则弹窗
struct NewRuleSheet: View {
    @Binding var name: String
    @Binding var intervalMinutes: Int
    @Binding var scope: RuleScope
    @Binding var enabled: Bool

    let onCreate: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建规则")
                .font(.title2)

            TextField("规则名称", text: $name)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 12) {
                Text("启用规则")
                Spacer(minLength: 12)
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            .glassCapsuleBackground()

            HStack {
                Text("切换间隔")
                Spacer()
                Stepper("\(intervalMinutes) 分钟", value: $intervalMinutes, in: 5...1440, step: 5)
            }

            HStack {
                Text("范围")
                Picker("", selection: $scope) {
                    Text("全局").tag(RuleScope.global)
                    Text("单屏").tag(RuleScope.screen)
                }
                .pickerStyle(.segmented)
                .padding(4)
                .glassControl(cornerRadius: 10)
            }

            Spacer()

            HStack {
                Spacer()
                Button("取消") { onCancel() }
                Button("创建") { onCreate() }
                    .glassActionButtonStyle()
            }
        }
        .padding(20)
        .glassSurface(cornerRadius: 16)
        .padding()
    }
}

// WeekdayPicker：工作日选择
struct WeekdayPicker: View {
    let selected: Binding<Set<Int>> // 选中集合（1-7）
    private let symbols = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    var body: some View {
        HStack {
            ForEach(1...7, id: \.self) { day in
                let isSelected = selected.wrappedValue.contains(day)
                Text(symbols[day - 1])
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background {
                        if isSelected {
                            if #available(macOS 26, *) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 8, style: .continuous))
                            } else {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(.ultraThinMaterial)
                            }
                        } else {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.accentColor.opacity(0.3), lineWidth: 0.5)
                        }
                    }
                    .onTapGesture {
                        toggle(day)
                    }
                    .animation(Glass.animation, value: isSelected)
            }
        }
    }

    private func toggle(_ day: Int) {
        var set = selected.wrappedValue
        if set.contains(day) {
            set.remove(day)
        } else {
            set.insert(day)
        }
        selected.wrappedValue = set
    }
}

// TimeRangePicker：时间范围选择
struct TimeRangePicker: View {
    @Binding var startMinutes: Int?
    @Binding var endMinutes: Int?

    var body: some View {
        HStack(spacing: 8) {
            Text("开始")
                .foregroundStyle(.secondary)
            DatePicker("", selection: startBinding, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
            Text("结束")
                .foregroundStyle(.secondary)
            DatePicker("", selection: endBinding, displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
            Button("清除") {
                startMinutes = nil
                endMinutes = nil
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    private var startBinding: Binding<Date> {
        Binding(
            get: { minutesToDate(startMinutes ?? 9 * 60) },
            set: { startMinutes = dateToMinutes($0) }
        )
    }

    private var endBinding: Binding<Date> {
        Binding(
            get: { minutesToDate(endMinutes ?? 18 * 60) },
            set: { endMinutes = dateToMinutes($0) }
        )
    }

    private func minutesToDate(_ minutes: Int) -> Date {
        let calendar = Calendar.current
        let hour = minutes / 60
        let minute = minutes % 60
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    private func dateToMinutes(_ date: Date) -> Int {
        let calendar = Calendar.current
        return calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }
}

extension RuleDetailView {
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.secondary)
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .frame(width: 70, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { rule.name ?? "新规则" },
            set: { rule.name = $0.isEmpty ? "新规则" : $0 }
        )
    }

    private var intervalBinding: Binding<Int> {
        Binding(
            get: { rule.intervalMinutes ?? 60 },
            set: { rule.intervalMinutes = $0 }
        )
    }
}

/// 菜单栏和自动切换页面共用同一个暂停开关，跨午夜后自动恢复显示。
struct RotationHoldToggle: View {
    @AppStorage(RotationOptions.hold) private var heldAt = 0.0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { tick in
            Toggle(isOn: Binding(get: {
                heldAt > 0 && Calendar.current.isDate(Date(timeIntervalSince1970: heldAt), inSameDayAs: tick.date)
            }, set: { RuleScheduler.shared.holdToday($0) })) {
                Label("今天不再自动更换", systemImage: "pause.circle")
            }
        }
    }
}

/// 常用方案直接选择，已有规则与权重配置保留在高级设置内。
struct RotationSettings<Advanced: View>: View {
    @ViewBuilder let advanced: () -> Advanced
    @State private var expanded = false
    @AppStorage(RotationOptions.morning) private var morning = false
    @AppStorage(RotationOptions.login) private var login = false
    @AppStorage(RotationOptions.week) private var week = false
    @AppStorage("autoLaunchEnabled") private var autoLaunch = false
    @Query(filter: #Predicate<MediaItem> { $0.isFavorite }) private var favorites: [MediaItem]
    @Query(filter: #Predicate<Rule> { $0.enabled }) private var active: [Rule]

    var body: some View {
        VStack(spacing: 14) {
            Picker("自动切换", selection: $expanded) {
                Text("快捷方案").tag(false)
                Text(active.isEmpty ? "高级规则" : "高级规则 · \(active.count)").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 258).padding(.top, 18)
            if expanded {
                advanced()
            } else {
                Form {
                    Section("自动切换") {
                        Toggle(isOn: $morning) { Label("每天早晨从收藏中换一张", systemImage: "sunrise") }
                        LabeledContent("08:00 – 12:00", value: "本地收藏 \(favorites.count) 张")
                            .font(.callout).foregroundStyle(.secondary)
                        Toggle(isOn: $login) { Label("登录 Mac 时随机更换", systemImage: "shuffle") }
                        if login && !autoLaunch {
                            SettingsLink { Label("在通用设置中开启「登录时打开」", systemImage: "gear") }
                        }
                    }
                    Section("所有自动切换") {
                        Toggle(isOn: $week) { Label("一周内尽量不重复", systemImage: "calendar") }
                        RotationHoldToggle()
                    }
                }
                .formStyle(.grouped).toggleStyle(.switch).frame(maxWidth: 640)
                .onAppear { autoLaunch = AutoLaunchService.isEnabled() }
            }
        }
    }
}
