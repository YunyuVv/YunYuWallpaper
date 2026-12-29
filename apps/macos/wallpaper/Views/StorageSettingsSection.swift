import SwiftUI
import SwiftData

/// 显示磁盘分布，素材交给原有画廊管理，缓存与历史日志分别确认。
struct StorageSettingsSection: View {
    let manageMedia: () -> Void
    var service: StorageService?
    @Environment(\.modelContext) private var context
    @State private var usage: StorageUsage?
    @State private var confirmation: StorageCleanup?
    @State private var pending: StorageCleanup?
    @State private var revision = 0
    @State private var busy = true
    @State private var failed = false

    var body: some View {
        SettingsSection(title: "存储空间") {
            SettingsGroup {
                summary
                if let usage {
                    row("我的壁纸", bytes: usage.media, color: .blue) {
                        Button("管理…", action: manageMedia)
                    }
                    row("应用程序", bytes: usage.application, color: .purple) { }
                    row("数据库与其他数据", bytes: usage.data, color: .secondary) { }
                        .help("包括数据库、偏好设置、桌面合成图和当天日志")
                    row("网络与预览缓存", bytes: usage.cache, color: .teal) {
                        Button("清理…") { confirmation = .cache }
                            .disabled(busy || usage.cache == 0)
                            .accessibilityLabel("清理网络与预览缓存")
                    }
                    row("历史日志", bytes: usage.oldLogs, color: .orange) {
                        Button("清理…") { confirmation = .oldLogs }
                            .disabled(busy || usage.oldLogs == 0)
                            .accessibilityLabel("清理历史日志")
                    }
                }
            }
            if failed || usage?.incomplete == true {
                Text(failed ? "部分文件未能清理，请重试" : "部分文件无法读取，仅显示已统计的用量")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: revision) { await update() }
        .alert(confirmation == .cache ? "清理网络与预览缓存？" : "清理历史日志？",
               isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
               presenting: confirmation) { kind in
            Button("清理", role: .destructive) { request(kind) }
            Button("取消", role: .cancel) { }
        } message: { kind in
            Text(kind == .cache ? "将清理图库、网络缓存和季节预览图，保留壁纸和收藏。" : "仅删除今天以前的应用日志。")
        }
    }

    /// 总量和分段条共用同一份快照，初次计算时不展示虚假的零值。
    private var summary: some View {
        VStack(spacing: 12) {
            HStack {
                Text("磁盘占用").fontWeight(.medium)
                Spacer()
                if let usage {
                    Text("约 \(formatted(usage.total))").fontWeight(.semibold).monospacedDigit()
                }
                if busy {
                    ProgressView().controlSize(.small).accessibilityLabel("正在统计存储空间")
                } else {
                    Button("刷新", systemImage: "arrow.clockwise") { request(nil) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("重新统计")
                }
            }
            if let usage, usage.total > 0 {
                Canvas { canvas, size in
                    let segments: [(Int64, Color)] = [(usage.media, .blue), (usage.application, .purple),
                        (usage.data, .secondary), (usage.cache, .teal), (usage.oldLogs, .orange)]
                    var x: CGFloat = 0
                    for (bytes, color) in segments where bytes > 0 {
                        let width = size.width * CGFloat(bytes) / CGFloat(usage.total)
                        canvas.fill(Path(CGRect(x: x, y: 0, width: width, height: size.height)), with: .color(color))
                        x += width
                    }
                }
                .frame(height: 9).clipShape(.capsule).accessibilityHidden(true)
            }
        }
        .padding(16)
    }

    /// 各类文件使用同一行样式，颜色仅辅助识别，名称与容量独立可读。
    private func row<Actions: View>(_ title: String, bytes: Int64, color: Color,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 0) {
            SettingsDivider()
            HStack(spacing: 10) {
                Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(title)
                Spacer(minLength: 0)
                Text(formatted(bytes)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                actions().controlSize(.small)
            }
            .frame(minHeight: 28)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    /// 采用与访达一致的十进制文件单位。
    private func formatted(_ bytes: Int64) -> String {
        bytes == 0 ? "0 KB" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// 刷新和清理均由视图任务驱动，避免重复点击启动并发清理。
    private func request(_ kind: StorageCleanup?) {
        guard !busy else { return }
        busy = true
        pending = kind
        revision += 1
    }

    /// 只从主线程提取当前库地址，清理后重新实测，取消或离开页面后不回写旧结果。
    private func update() async {
        busy = true
        failed = false
        defer { if !Task.isCancelled { busy = false } }
        let storage = service ?? StorageService(store: context.container.configurations.first?.url)
        if let kind = pending {
            pending = nil
            do {
                try await storage.clean(kind)
                LogCenter.log(kind == .cache ? "[存储] 已清理网络与预览缓存" : "[存储] 已清理历史日志")
            } catch is CancellationError { return }
            catch {
                failed = true
                LogCenter.log("[存储] 清理失败：\(error.localizedDescription)", level: .warning)
            }
        }
        guard let snapshot = try? await storage.scan(), !Task.isCancelled else { return }
        usage = snapshot
        if snapshot.incomplete { LogCenter.log("[存储] 部分文件无法统计", level: .warning) }
    }
}
