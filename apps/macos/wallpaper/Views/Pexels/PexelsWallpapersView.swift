import AppKit // NSWorkspace
import SwiftUI // SwiftUI
import SwiftData // SwiftData

// PexelsWallpapersView：Pexels 壁纸页面（两栏中的内容栏）
struct PexelsWallpapersView: View { // 页面视图
    @Environment(\.modelContext) private var modelContext // 数据上下文
    @Bindable var store: PexelsWallpaperStore // Pexels 状态

    @State private var previewItem: PexelsMediaItem? // 当前预览项
    @State private var showAPIKeyEditor = false // 是否展开 API Key 编辑器

    @State private var keyDraft = ""
    private let gridMinWidth: CGFloat = 260 // 最小卡片宽度
    private let gridSpacing: CGFloat = 18 // 网格间距

    var body: some View { // 主体
        Group {
            if !configured {
                ContentUnavailableView {
                    Label("连接 Pexels", systemImage: "camera")
                } actions: {
                    Button("配置 API 密钥", action: editKey)
                }
            } else {
                content.padding(.horizontal, 12)
            }
        }
        .navigationTitle("Pexels")
        .onChange(of: store.filter) { search() }
        .onChange(of: store.orientation) { search() }
        .onChange(of: store.perPage) { search() }
        .onChange(of: store.prefer4K) { search() }
        .searchable(text: $store.query, prompt: "搜索壁纸")
        .onSubmit(of: .search) { search() }
        .toolbar { toolbar }
        .task {
            if configured && store.items.isEmpty { await store.load() }
        }
        .sheet(isPresented: $showAPIKeyEditor) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Pexels API 密钥").font(.headline)
                SecureField("API 密钥", text: $keyDraft)
                HStack {
                    Spacer()
                    Button("取消") { showAPIKeyEditor = false }.keyboardShortcut(.cancelAction)
                    Button("完成") {
                        store.apiKey = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        showAPIKeyEditor = false
                        search()
                    }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 380)
        }
        .sheet(item: $previewItem) { item in // 预览弹窗
            PexelsPreviewSheetView( // 预览页
                item: item, // 当前媒体
                apiKey: store.apiKey, // 鉴权 Key
                onSave: {
                    Task { // 异步保存
                        await store.downloadToLibrary(item, modelContext: modelContext) // 保存到素材库
                    }
                },
                onClose: {
                    previewItem = nil // 关闭
                }
            )
            .frame(minWidth: 920, minHeight: 620) // 弹窗尺寸
        }
        .overlay(alignment: .top) { // 保存进度提示
            if !store.downloadingIDs.isEmpty, let progress = overallDownloadProgress { // 有下载任务时显示
                HStack(spacing: 10) { // 横向布局
                    ProgressView(value: progress, total: 1) // 总进度条
                        .frame(width: 120) // 固定宽度避免抖动
                    Text("正在保存素材（\(overallDownloadPercentText(progress))）") // 百分比文案
                        .font(.subheadline) // 字号
                        .foregroundStyle(.secondary) // 次级色
                }
                .padding(.horizontal, 14) // 水平内边距
                .padding(.vertical, 9) // 垂直内边距
                .glassPanel(cornerRadius: 12) // 玻璃背景
                .padding(.top, 10) // 顶部留白
            }
        }
    }

    private var configured: Bool { !store.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    // editKey：只编辑临时副本，确认时再更新已有偏好。
    private func editKey() {
        keyDraft = store.apiKey
        showAPIKeyEditor = true
    }

    // search：搜索和切换筛选项时从第一页开始。
    private func search() {
        guard configured, !store.isLoading else { return }
        Task { await store.resetAndLoad() }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if configured {
            ToolbarItemGroup {
                Button("上一页", systemImage: "chevron.left") { Task { await store.prevPage() } }
                    .disabled(store.page <= 1 || store.isLoading)
                Text("第 \(store.page) 页").font(.callout.monospacedDigit())
                Button("下一页", systemImage: "chevron.right") { Task { await store.nextPage() } }
                    .disabled(store.isLoading)
            }
            ToolbarItemGroup {
                Menu("筛选", systemImage: "slider.horizontal.3") {
                    Picker("类型", selection: $store.filter) {
                        ForEach(PexelsMediaFilter.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("方向", selection: $store.orientation) {
                        ForEach(PexelsOrientation.allCases) { Text($0.displayName).tag($0) }
                    }
                    Picker("每页数量", selection: $store.perPage) {
                        ForEach([12, 24, 40], id: \.self) { Text("\($0) 张").tag($0) }
                    }
                    Toggle("优先 4K", isOn: $store.prefer4K)
                    Divider()
                    Button("编辑 API 密钥", action: editKey)
                }
                .disabled(store.isLoading)
                Button("刷新", systemImage: "arrow.clockwise") { Task { await store.load() } }
                    .disabled(store.isLoading)
            }
        }
    }

    @ViewBuilder
    private var content: some View { // 内容区
        if store.isLoading && store.items.isEmpty { // 首次加载
            loadingView // 加载态
        } else if let errorMessage = store.errorMessage, store.items.isEmpty { // 错误态
            errorView(message: errorMessage) // 错误视图
        } else if store.items.isEmpty {
            ContentUnavailableView.search(text: store.query)
        } else { // 正常态
            GeometryReader { proxy in // 容器内布局
                let columnCount = gridColumnCount(for: proxy.size.width) // 计算列数
                ScrollView { // 仅素材区域滚动
                    PexelsWaterfallLayout(columns: columnCount, spacing: gridSpacing) { // 瀑布流布局（短列优先）
                        ForEach(store.items) { item in // 遍历媒体
                            PexelsMediaCard( // 媒体卡片
                                item: item, // 媒体
                                isDownloading: store.downloadingIDs.contains(item.id), // 下载状态
                                downloadProgress: store.downloadProgressByID[item.id], // 下载百分比
                                aspectRatio: cardAspectRatio(for: item), // 每项按原始比例展示
                                onPreview: {
                                    previewItem = item // 打开预览
                                    LogCenter.log("[Pexels] 打开预览：\(item.title)") // 日志
                                },
                                onDownload: {
                                    Task { // 异步下载
                                        await store.downloadToLibrary(item, modelContext: modelContext) // 下载保存
                                    }
                                }
                            )
                            .contextMenu { // 右键菜单
                                Button("预览") { // 预览
                                    previewItem = item // 打开预览
                                    LogCenter.log("[Pexels] 右键预览：\(item.title)") // 日志
                                }
                                Button("保存到素材库") { // 下载
                                    Task { await store.downloadToLibrary(item, modelContext: modelContext) } // 下载
                                }
                                Button("打开来源链接") { // 来源链接
                                    NSWorkspace.shared.open(item.detailURL) // 打开浏览器
                                }
                            }
                        }
                    }
                    .frame(width: max(1, proxy.size.width - 24), alignment: .topLeading) // 内容左右留白
                    .padding(.vertical, 8) // 顶部留白
                }
                .padding(.horizontal, 12) // 列表左右间距
                .scrollIndicators(.hidden) // 隐藏滚动条
            }
            .frame(maxHeight: .infinity) // 占满素材容器
        }
    }

    private func gridColumnCount(for width: CGFloat) -> Int { // 计算网格列数
        let usableWidth = max(width, gridMinWidth) // 有效宽度
        let estimate = Int((usableWidth + gridSpacing) / (gridMinWidth + gridSpacing)) // 估算列数
        return max(estimate, 1) // 至少一列
    }

    private func cardAspectRatio(for item: PexelsMediaItem) -> CGFloat { // 计算单项比例
        if item.kind == .video, let previewRatio = item.previewAspectRatio { // 视频使用预览图比例
            return CGFloat(previewRatio) // 预览图比例
        }
        let ratio = CGFloat(item.width) / max(CGFloat(item.height), 1) // 原始宽高比
        return min(max(ratio, 0.55), 2.2) // 限制极端值，避免卡片过高/过扁
    }

    private var overallDownloadProgress: Double? { // 汇总下载进度（多任务取平均）
        let values = Array(store.downloadProgressByID.values) // 所有任务进度
        guard !values.isEmpty else { return nil } // 没有任务则不显示
        let total = values.reduce(0, +) // 总和
        return min(max(total / Double(values.count), 0), 1) // 平均并限制到 0...1
    }

    private func overallDownloadPercentText(_ progress: Double) -> String { // 百分比文案
        let percent = Int(progress * 100) // 转整数
        if store.downloadProgressByID.count <= 1 { // 单任务
            return "\(percent)%" // 仅显示百分比
        }
        return "\(percent)% / \(store.downloadProgressByID.count) 项" // 多任务显示项数
    }

    private var loadingView: some View { // 加载视图
        VStack(spacing: 10) { // 垂直布局
            ProgressView() // 加载圈
            Text("正在加载 Pexels 素材...") // 文案
                .foregroundStyle(.secondary) // 次级色
        }
        .frame(maxWidth: .infinity) // 居中
        .frame(maxHeight: .infinity) // 占满容器
    }

    private func errorView(message: String) -> some View { // 错误视图
        VStack(spacing: 10) { // 垂直布局
            Image(systemName: "exclamationmark.triangle") // 图标
                .font(.system(size: 28)) // 大小
                .foregroundStyle(.secondary) // 次级色
            Text("加载失败") // 标题
                .font(.headline) // 字号
            Text(message) // 错误信息
                .foregroundStyle(.secondary) // 次级色
                .multilineTextAlignment(.center) // 居中
            Button("重试") { // 重试
                Task { await store.load() } // 拉取
            }
        }
        .frame(maxWidth: .infinity) // 居中
        .frame(maxHeight: .infinity) // 占满容器
    }
}

// PexelsMediaCard：Pexels 媒体卡片
private struct PexelsMediaCard: View { // 卡片视图
    let item: PexelsMediaItem // 媒体数据
    let isDownloading: Bool // 下载状态
    let downloadProgress: Double? // 下载百分比（0...1）
    let aspectRatio: CGFloat // 卡片比例（宽/高）
    let onPreview: () -> Void // 预览回调
    let onDownload: () -> Void // 下载回调

    @State private var isHovering = false // 悬停态

    var body: some View { // 主体
        ZStack(alignment: .topTrailing) { // 媒体 + 角标
            AsyncImage(url: item.previewURL) { phase in // 异步缩略图
                switch phase { // 状态分支
                case .empty:
                    ZStack {
                        Rectangle().fill(.black.opacity(0.06)) // 占位背景
                        ProgressView() // 进度
                    }
                case .success(let image):
                    image
                        .resizable() // 可缩放
                        .scaledToFill() // 填充
                case .failure:
                    ZStack {
                        Rectangle().fill(.black.opacity(0.06)) // 占位背景
                        Image(systemName: item.kind == .video ? "film" : "photo") // 图标
                            .foregroundStyle(.secondary) // 次级色
                    }
                @unknown default:
                    EmptyView() // 兜底
                }
            }
            .aspectRatio(aspectRatio, contentMode: .fit) // 保持比例展示
            .clipShape(.rect(cornerRadius: 14)) // 圆角
            .overlay(alignment: .bottomLeading) { // 悬停信息层
                if isHovering {
                    hoverOverlay // 信息层
                        .transition(.opacity) // 渐显
                }
            }

            if item.kind == .video && !isDownloading {
                Label("视频", systemImage: "play.fill")
                    .font(.caption2).padding(.horizontal, 8).padding(.vertical, 5)
                    .background(.black.opacity(0.55), in: Capsule())
                    .foregroundStyle(.white).padding(10)
            }
            if isDownloading { // 下载中
                Text("\(Int((downloadProgress ?? 0) * 100))%") // 百分比
                    .font(.caption2) // 小字号
                    .padding(.horizontal, 8) // 左右内边距
                    .padding(.vertical, 5) // 上下内边距
                    .background(.black.opacity(0.55), in: Capsule()) // 背景
                    .foregroundStyle(.white) // 前景色
                    .padding(10) // 外边距
            }
        }
        .background(Color.clear) // 透明背景
        .clipShape(.rect(cornerRadius: 14)) // 圆角
        .contentShape(.rect(cornerRadius: 14)) // 命中范围限定到卡片
        .onTapGesture { // 单击预览
            onPreview() // 打开预览
        }
        .onHover { hovering in // 悬停
            withAnimation(.easeInOut(duration: 0.15)) { // 动画
                isHovering = hovering // 更新状态
            }
        }
        .onChange(of: item.id) { _, _ in // 网格复用时重置悬停态
            isHovering = false // 防止状态串卡
        }
    }

    private var hoverOverlay: some View { // 悬停信息层
        VStack(alignment: .leading, spacing: 8) {
            Text(item.title) // 标题
                .font(.headline) // 字号
                .foregroundStyle(.white) // 白色
                .lineLimit(1) // 单行
            HStack(spacing: 10) { // 元信息
                Text(item.resolutionText) // 分辨率
                if let durationText = item.durationText { // 时长
                    Text(durationText) // 文案
                }
                Text("作者：\(item.author)") // 作者
                    .lineLimit(1) // 单行
            }
            .font(.caption) // 小字
            .foregroundStyle(.white.opacity(0.9)) // 白色次级
            HStack(spacing: 8) { // 快捷按钮
                Button("预览") { onPreview() } // 预览
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("保存") { onDownload() } // 下载
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12) // 内边距
        .frame(maxWidth: .infinity, alignment: .leading) // 左对齐
        .background( // 渐变底
            LinearGradient(
                colors: [.black.opacity(0.8), .black.opacity(0.5), .clear],
                startPoint: .bottom,
                endPoint: .top
            )
        )
    }
}
