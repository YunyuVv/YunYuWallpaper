import AppKit
import Observation

// DesktopWallpaperAccess：隔离系统壁纸读写，独立检查使用内存后端，不改用户桌面。
@MainActor
protocol DesktopWallpaperAccess {
    func displays() -> [DesktopAtmosphereDisplay]
    func currentImage(for id: String) -> DesktopImageSource?
    func setImage(_ source: DesktopImageSource, for id: String) throws
}

// DesktopAtmosphereUpdating：窗口协调器仅调用配置和事件入口，检查可替换成无副作用实现。
@MainActor
protocol DesktopAtmosphereUpdating {
    func configure(_ value: DesktopAtmosphereConfiguration)
    func refresh()
    func stop()
}

// SystemDesktopWallpaperAccess：只通过 NSWorkspace 公开 API 设置系统壁纸，不创建覆盖窗口。
@MainActor
final class SystemDesktopWallpaperAccess: DesktopWallpaperAccess {
    // displays：快照屏幕几何和菜单栏/Dock 之外的可用区域。
    func displays() -> [DesktopAtmosphereDisplay] {
        NSScreen.screens.map {
            DesktopAtmosphereDisplay(id: ScreenHelper.screenIdentifier($0), size: $0.frame.size,
                pixelSize: CGSize(width: $0.frame.width * $0.backingScaleFactor, height: $0.frame.height * $0.backingScaleFactor),
                visibleRect: $0.visibleFrame.offsetBy(dx: -$0.frame.minX, dy: -$0.frame.minY))
        }
    }

    // currentImage：读取原图片和公开显示选项，原图未被复制或改写。
    func currentImage(for id: String) -> DesktopImageSource? {
        guard let screen = ScreenHelper.screenByID(id), let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let scaling = (options[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue
        let clipping = (options[.allowClipping] as? NSNumber)?.boolValue ?? true
        let color = (options[.fillColor] as? NSColor)?.usingColorSpace(.deviceRGB) ?? .black
        let fit: DesktopImageFit = scaling == NSImageScaling.scaleAxesIndependently.rawValue ? .stretch : scaling == NSImageScaling.scaleNone.rawValue ? .center : clipping ? .fill : .fit
        return DesktopImageSource(url: url, options: DesktopImageOptions(scaling: scaling, allowsClipping: clipping,
            background: [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent], fit: fit))
    }

    // setImage：屏幕断开时不回退到所有屏幕，避免修改其他显示器。
    func setImage(_ source: DesktopImageSource, for id: String) throws {
        guard let screen = ScreenHelper.screenByID(id) else { throw NSError(domain: "DesktopAtmosphere", code: 1, userInfo: [NSLocalizedDescriptionKey: "目标屏幕已断开"]) }
        var url = source.url
        if let bookmark = source.bookmarkData {
            var stale = false
            url = try URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale)
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let rgba = source.options.background
        let color = rgba.count == 4 ? NSColor(red: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3]) : .black
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
            .imageScaling: NSNumber(value: source.options.scaling), .allowClipping: NSNumber(value: source.options.allowsClipping), .fillColor: color
        ])
    }
}

// DesktopAtmosphereService：协调一次合成、系统应用与关闭恢复，空闲不轮询或保留全屏图层。
@MainActor
@Observable
final class DesktopAtmosphereService: DesktopAtmosphereUpdating {
    static let shared: DesktopAtmosphereService = {
        let paths = AppDataPaths.current
        return DesktopAtmosphereService(access: SystemDesktopWallpaperAccess(),
            renderer: DesktopWallpaperRenderer(directory: paths.desktop), stateURL: paths.desktopState)
    }()

    private(set) var isUpdating = false
    private(set) var lastError: String?
    @ObservationIgnored private let access: any DesktopWallpaperAccess
    @ObservationIgnored private let renderer: any DesktopImageRendering
    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private var records: [String: DesktopAtmosphereRecord]
    @ObservationIgnored private var configuration = DesktopAtmosphereConfiguration(enabled: false, season: .winter, intensity: .subtle)
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var videoActive = false

    // init：注入后端与恢复文件，测试不会读取正式应用偏好或修改系统壁纸。
    init(access: any DesktopWallpaperAccess, renderer: any DesktopImageRendering, stateURL: URL) {
        self.access = access
        self.renderer = renderer
        self.stateURL = stateURL
        records = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode([String: DesktopAtmosphereRecord].self, from: $0) } ?? [:]
    }

    /// 只有系统仍在使用已登记合成图时才回溯原图，外部换图后立即以系统读数为准。
    func originalImageURL(for id: String) -> URL? {
        originalImage(for: id)?.url
    }

    /// 换图及撤销都使用真实屏幕编号，不把拔出的屏幕解释为“所有屏幕”。
    var screenIDs: [String] { access.displays().map(\.id) }

    /// 屏幕断开后仍须保护季节装饰恢复记录引用的原图。
    var protectedImages: [URL] {
        let connected = Set(screenIDs)
        return connected.compactMap { originalImageURL(for: $0) }
            + records.compactMap { connected.contains($0.key) ? nil : $0.value.source.url }
    }

    /// 连同适配方式和书签保存原图，避免撤销时二次合成季节装饰。
    func originalImage(for id: String) -> DesktopImageSource? {
        guard let current = access.currentImage(for: id) else { return nil }
        if let record = records[id], Self.sameURL(record.appliedURL, current.url) { return record.source }
        return current
    }

    // configure：相同设置不重复调度，变化时取消旧合成并应用或恢复当前屏幕。
    func configure(_ value: DesktopAtmosphereConfiguration) {
        guard value != configuration || (task == nil && !records.isEmpty && !value.enabled) else { return }
        configuration = value
        refresh()
    }

    // refresh：只由设置、屏幕、Space 和唤醒事件触发，串行处理当前连接的屏幕。
    func refresh() {
        revision += 1
        task?.cancel()
        guard !videoActive else { isUpdating = false; return }
        let version = revision
        let settings = configuration
        isUpdating = true
        lastError = nil
        task = Task { [weak self] in
            guard let self else { return }
            defer { if revision == version { isUpdating = false; task = nil } }
            for display in access.displays() {
                guard revision == version, !Task.isCancelled else { return }
                do {
                    guard let current = access.currentImage(for: display.id) else { continue }
                    let record = records[display.id]
                    if settings.enabled {
                        let matching = records.values.first { Self.sameURL($0.appliedURL, current.url) }
                        if matching == nil, await renderer.isGeneratedImage(current.url) {
                            throw NSError(domain: "DesktopAtmosphere", code: 3, userInfo: [NSLocalizedDescriptionKey: "原图记录缺失，请重新选择图片壁纸"])
                        }
                        let source = matching?.source ?? current
                        try await apply(source: source, display: display, settings: settings, version: version, expectedURL: current.url)
                    } else if let record {
                        if Self.sameURL(current.url, record.appliedURL) { try access.setImage(record.source, for: display.id) }
                        records.removeValue(forKey: display.id)
                        try saveRecords()
                    }
                } catch is CancellationError { return }
                catch { report(error) }
            }
            await pruneCache()
        }
    }

    // applyImage：三个应用入口统一等待此流程，生成期间原文件的安全访问由调用方持有。
    func applyImage(url: URL, to screenID: String?, fitMode: DesktopImageFit,
                    onApplied: (String) -> Void = { _ in }) async throws {
        let bookmark = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        let source = DesktopImageSource(url: url, options: Self.options(for: fitMode), bookmarkData: bookmark)
        let ids = screenIDs.filter { screenID == nil || $0 == screenID }
        try await applyImages(Dictionary(uniqueKeysWithValues: ids.map { ($0, source) }), onApplied: onApplied)
    }

    /// 每屏使用独立来源，开始时固定整组目标。逐屏报告成功，后续屏幕失败也能追踪已生效的部分。
    func applyImages(_ sources: [String: DesktopImageSource], onApplied: (String) -> Void) async throws {
        let targets = access.displays().filter { sources[$0.id] != nil }
        guard !targets.isEmpty, targets.count == sources.count else {
            throw NSError(domain: "DesktopAtmosphere", code: 2, userInfo: [NSLocalizedDescriptionKey: "目标屏幕已断开"])
        }
        let initial = targets.map { ($0, access.currentImage(for: $0.id)?.url) }
        revision += 1
        task?.cancel()
        let version = revision
        let settings = configuration
        isUpdating = true
        lastError = nil
        defer { if revision == version { isUpdating = false } }
        for (display, expected) in initial {
            guard let source = sources[display.id] else { continue }
            try await apply(source: source, display: display, settings: settings, version: version, expectedURL: expected)
            onApplied(display.id)
        }
        await pruneCache()
        try Task.checkCancellation()
        guard version == revision else { throw CancellationError() }
    }

    // setVideoActive：视频播放期间不生成底层图片，停止视频后按事件恢复图片氛围。
    func setVideoActive(_ active: Bool) {
        guard videoActive != active else { return }
        videoActive = active
        if active { stop() } else { refresh() }
    }

    // stop：退出或视频启动时取消工作，已应用静态壁纸由系统继续显示。
    func stop() {
        revision += 1
        task?.cancel()
        task = nil
        isUpdating = false
    }

    // apply：过期结果和合成期间外部替换的壁纸均不能覆盖最新桌面状态。
    private func apply(source: DesktopImageSource, display: DesktopAtmosphereDisplay, settings: DesktopAtmosphereConfiguration, version: Int, expectedURL: URL?) async throws {
        let outputURL = settings.enabled ? try await renderer.render(source: source, display: display, season: settings.season, intensity: settings.intensity) : source.url
        try Task.checkCancellation()
        guard version == revision, Self.sameURL(access.currentImage(for: display.id)?.url, expectedURL) else { throw CancellationError() }
        if settings.enabled {
            let previous = records[display.id]
            records[display.id] = DesktopAtmosphereRecord(source: source, appliedURL: outputURL)
            do {
                try saveRecords() // 应用前保存原图，进程中断后仍可以恢复
                if !Self.sameURL(expectedURL, outputURL) {
                    let baked = DesktopImageSource(url: outputURL, options: Self.options(for: .stretch))
                    try access.setImage(baked, for: display.id)
                }
            } catch {
                records[display.id] = previous
                try? saveRecords()
                throw error
            }
        } else {
            try access.setImage(source, for: display.id)
            records.removeValue(forKey: display.id)
            try saveRecords()
        }
    }

    // options：沿用原有系统适配选项，后台合成另保留真实的平铺模式。
    private static func options(for mode: DesktopImageFit) -> DesktopImageOptions {
        let scaling: NSImageScaling = mode == .stretch ? .scaleAxesIndependently : (mode == .center || mode == .tile) ? .scaleNone : .scaleProportionallyUpOrDown
        return DesktopImageOptions(scaling: scaling.rawValue, allowsClipping: mode == .fill || mode == .stretch || mode == .tile, fit: mode)
    }

    // sameURL：按实际文件路径比较，兼容系统返回绝对 URL、相对 URL 和 /var 符号链接。
    private static func sameURL(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.resolvingSymlinksInPath().standardizedFileURL.path == rhs.resolvingSymlinksInPath().standardizedFileURL.path
    }

    // saveRecords：只写独立恢复记录，不修改素材库或用户源文件。
    private func saveRecords() throws {
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: stateURL, options: .atomic)
    }

    // pruneCache：限制未使用缓存数量和字节，当前连接和断开屏幕的已应用输出都保留。
    private func pruneCache() async {
        let protected = Set(records.values.map(\.appliedURL) + access.displays().compactMap { access.currentImage(for: $0.id)?.url })
        do { try await renderer.trim(protecting: protected) }
        catch { LogCenter.log("[桌面氛围] 缓存清理失败：\(error.localizedDescription)", level: .warning) }
    }

    // report：后台设置失败留在必要状态中，不弹出打断工作的对话框。
    private func report(_ error: Error) {
        lastError = error.localizedDescription
        LogCenter.log("[桌面氛围] \(error.localizedDescription)", level: .error)
    }
}
