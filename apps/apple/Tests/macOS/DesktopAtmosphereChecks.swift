import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Darwin

// LogCenter：独立检查只输出诊断，不写正式应用日志。
enum LogCenter {
    enum Level { case warning, error }
    // log：打印服务错误供检查定位。
    static func log(_ message: String, level: Level? = nil) { print(message) }
}

// MemoryDesktopAccess：内存模拟多屏系统壁纸，所有设置只改变测试字典。
@MainActor
final class MemoryDesktopAccess: DesktopWallpaperAccess {
    var screens: [DesktopAtmosphereDisplay] = []
    var images: [String: DesktopImageSource] = [:]
    var blocked: String?
    var writes = 0
    var reads = 0
    // displays：返回检查自己的屏幕快照。
    func displays() -> [DesktopAtmosphereDisplay] { screens }
    // currentImage：记录读取次数以检查空闲时没有轮询。
    func currentImage(for id: String) -> DesktopImageSource? { reads += 1; return images[id] }
    // setImage：只更新内存状态，不调用 NSWorkspace。
    func setImage(_ source: DesktopImageSource, for id: String) throws {
        if blocked == id { throw CocoaError(.fileWriteNoPermission) }
        images[id] = source
        writes += 1
    }
}

// DelayedDesktopRenderer：可控延迟模拟用户在合成期间关闭或更换设置。
actor DelayedDesktopRenderer: DesktopImageRendering {
    let renderer: DesktopWallpaperRenderer
    // init：复用真实合成器，延迟只用于制造并发时序。
    init(renderer: DesktopWallpaperRenderer) { self.renderer = renderer }
    // render：等待后调用正式生成逻辑。
    func render(source: DesktopImageSource, display: DesktopAtmosphereDisplay, season: WindowDecorationSeason, intensity: DesktopAtmosphereIntensity) async throws -> URL {
        try await Task.sleep(for: .milliseconds(250))
        return try await renderer.render(source: source, display: display, season: season, intensity: intensity)
    }
    // trim：委托正式缓存清理逻辑。
    func trim(protecting urls: Set<URL>) async throws { try await renderer.trim(protecting: urls) }
    // isGeneratedImage：委托正式缓存识别逻辑。
    func isGeneratedImage(_ url: URL) async -> Bool { await renderer.isGeneratedImage(url) }
}

// DesktopAtmosphereChecks：使用真实图片和内存壁纸后端验证恢复、缓存、并发与低空闲开销。
@main
struct DesktopAtmosphereChecks {
    // main：仅使用临时目录和测试偏好，不访问用户当前壁纸。
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("desktop-atmosphere-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let originalURL = try fixture(at: root.appendingPathComponent("original.png"), red: 0.13)
        let secondURL = try fixture(at: root.appendingPathComponent("second.png"), red: 0.28)
        let originalData = try Data(contentsOf: originalURL)
        let options = DesktopImageOptions(scaling: 3, allowsClipping: false, fit: .fit)
        let source = DesktopImageSource(url: originalURL, options: options)
        let display = DesktopAtmosphereDisplay(id: "first", size: CGSize(width: 960, height: 540), pixelSize: CGSize(width: 1920, height: 1080), visibleRect: CGRect(x: 0, y: 30, width: 960, height: 486))
        let renderer = DesktopWallpaperRenderer(directory: root.appendingPathComponent("cache"), maximumFiles: 8)
        try await checkRendering(renderer: renderer, source: source, display: display)
        try await checkLifecycle(root: root, renderer: renderer, source: source, secondURL: secondURL, display: display)
        try await checkCancellation(root: root, renderer: renderer, source: source, secondURL: secondURL, display: display)
        try await checkCacheLimit(root: root, source: source, display: display)
        try await checkMissingRecord(root: root, renderer: renderer, source: source, display: display)
        try await WallpaperChangeChecks.run(root: root, renderer: renderer, first: source, second: secondURL, display: display)
        let unchangedData = try Data(contentsOf: originalURL)
        precondition(unchangedData == originalData, "原图不能被合成流程改写")
        print("静态桌面氛围：全部检查通过，未修改真实系统壁纸")
    }

    // checkMissingRecord：恢复文件异常时保持当前桌面并报告原因，不能反复在合成图上叠图。
    private static func checkMissingRecord(root: URL, renderer: DesktopWallpaperRenderer, source: DesktopImageSource, display: DesktopAtmosphereDisplay) async throws {
        let access = MemoryDesktopAccess()
        access.screens = [display]
        let baked = try await renderer.render(source: source, display: display, season: .winter, intensity: .subtle)
        access.images[display.id] = DesktopImageSource(url: baked, options: source.options)
        let service = DesktopAtmosphereService(access: access, renderer: renderer, stateURL: root.appendingPathComponent("missing-record.json"))
        defer { service.stop() }
        service.configure(DesktopAtmosphereConfiguration(enabled: true, season: .spring, intensity: .subtle))
        for _ in 0..<2000 {
            if !service.isUpdating { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(!service.isUpdating && service.lastError != nil && access.writes == 0, "缺失原图记录时不能再次叠图或覆盖桌面")
        try await service.applyImage(url: source.url, to: display.id, fitMode: .fill)
        precondition(service.lastError == nil && access.images[display.id]?.url != source.url, "重新选择原图后应恢复正常应用")
        precondition(service.originalImageURL(for: display.id) == source.url, "合成图应关联实际原图")
        access.images[display.id] = DesktopImageSource(url: baked, options: source.options)
        precondition(service.originalImageURL(for: display.id) == baked, "外部切换后不能继续显示历史原图")
    }

    // fixture：生成已知颜色和尺寸的原图，便于检验适配与原文件不变。
    private static func fixture(at url: URL, red: CGFloat) throws -> URL {
        let c = CGContext(data: nil, width: 640, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(red: red, green: 0.25, blue: 0.3, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 640, height: 320))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, c.makeImage()!, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return url
    }

    // checkRendering：检查四季实际图案、屏幕尺寸、适配、缓存命中和 4K 首次生成成本。
    private static func checkRendering(renderer: DesktopWallpaperRenderer, source: DesktopImageSource, display: DesktopAtmosphereDisplay) async throws {
        var directory: URL?
        if let index = CommandLine.arguments.firstIndex(of: "--preview"), CommandLine.arguments.indices.contains(index + 1) {
            directory = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try FileManager.default.createDirectory(at: directory!, withIntermediateDirectories: true)
        }
        for season in WindowDecorationSeason.seasons {
            let url = try await renderer.render(source: source, display: display, season: season, intensity: .standard)
            let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url))!
            precondition(bitmap.pixelsWide == 1920 && bitmap.pixelsHigh == 1080)
            let before = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let again = try await renderer.render(source: source, display: display, season: season, intensity: .standard)
            precondition(url == again)
            let after = try again.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            precondition(after == before, "缓存命中不能重新写图片")
            let context = CGContext(data: nil, width: 960, height: 540, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            DesktopSeasonArtwork.draw(in: context, display: display, season: season, intensity: .standard)
            let artwork = NSBitmapImageRep(cgImage: context.makeImage()!)
            let pixels = artwork.bitmapData!
            var visible = 0
            for x in 0..<960 {
                for y in 0..<540 where pixels[y * artwork.bytesPerRow + x * 4 + 3] > 2 {
                    visible += 1
                    let point = CGPoint(x: CGFloat(x) + 0.5, y: 540 - CGFloat(y) - 0.5)
                    precondition(display.visibleRect.contains(point), "图案不能进入菜单栏或 Dock")
                    precondition(point.x < 400 && point.y < 180, "图案只应在左下方少量分布")
                }
            }
            precondition(visible > 100 && visible < 960 * 540 / 20, "四季图案应可见且只占少量面积")
            if let directory {
                let path = directory.appendingPathComponent("\(season.rawValue).jpg")
                if FileManager.default.fileExists(atPath: path.path) { try FileManager.default.removeItem(at: path) }
                try FileManager.default.copyItem(at: url, to: path)
            }
        }
        for fit in [DesktopImageFit.fill, .fit, .stretch, .center, .tile] {
            var options = source.options
            options.fit = fit
            let url = try await renderer.render(source: DesktopImageSource(url: source.url, options: options), display: display, season: .spring, intensity: .subtle)
            let bitmap = NSBitmapImageRep(data: try Data(contentsOf: url))!
            let top = bitmap.colorAt(x: 960, y: 2)!.usingColorSpace(.deviceRGB)!
            let black = top.redComponent < 0.03 && top.greenComponent < 0.03
            precondition(black == (fit == .fit || fit == .center), "适应/居中应保留边缘背景，其余模式应铺满")
        }
        let large = DesktopAtmosphereDisplay(id: "4k", size: CGSize(width: 1920, height: 1080), pixelSize: CGSize(width: 3840, height: 2160), visibleRect: CGRect(x: 0, y: 32, width: 1920, height: 1024))
        let start = Date()
        let cpu = cpuSeconds()
        let baseline = memoryBytes()
        var peak = baseline
        var completed = false
        let generation = Task {
            defer { completed = true }
            return try await renderer.render(source: source, display: large, season: .summer, intensity: .subtle)
        }
        while !completed {
            peak = max(peak, memoryBytes())
            try await Task.sleep(for: .milliseconds(5))
        }
        _ = try await generation.value
        print(String(format: "独立 4K 首次合成：耗时 %.3f 秒，CPU 时间 %.3f 秒，5ms 采样内存峰值增量 %.1f MB", Date().timeIntervalSince(start), cpuSeconds() - cpu, Double(peak - baseline) / 1048576))
        let cached = Date()
        _ = try await renderer.render(source: source, display: large, season: .summer, intensity: .subtle)
        print(String(format: "独立 4K 缓存命中：%.4f 秒", Date().timeIntervalSince(cached)))
    }

    // checkLifecycle：多屏原图/选项恢复、外部换图保护、重启恢复以及空闲无轮询。
    private static func checkLifecycle(root: URL, renderer: DesktopWallpaperRenderer, source: DesktopImageSource, secondURL: URL, display: DesktopAtmosphereDisplay) async throws {
        let access = MemoryDesktopAccess()
        let other = DesktopAtmosphereDisplay(id: "second", size: display.size, pixelSize: display.pixelSize, visibleRect: display.visibleRect)
        access.screens = [display, other]
        access.images = [display.id: source, other.id: source]
        let state = root.appendingPathComponent("state.json")
        let service = DesktopAtmosphereService(access: access, renderer: renderer, stateURL: state)
        defer { service.stop() }
        let enabled = DesktopAtmosphereConfiguration(enabled: true, season: .autumn, intensity: .subtle)
        let disabled = DesktopAtmosphereConfiguration(enabled: false, season: .autumn, intensity: .subtle)
        service.configure(enabled)
        try await settle(service)
        precondition(access.writes == 2 && access.images[display.id]?.url != source.url)
        let writes = access.writes
        service.configure(enabled)
        try await settle(service)
        precondition(access.writes == writes, "相同设置不重复应用")
        service.configure(disabled)
        try await settle(service)
        precondition(access.images[display.id] == source && access.images[other.id] == source, "关闭应恢复每个屏幕的原图和选项")
        service.configure(enabled)
        try await settle(service)
        let external = DesktopImageSource(url: secondURL, options: source.options)
        access.images[display.id] = external
        service.configure(disabled)
        try await settle(service)
        precondition(access.images[display.id] == external, "外部已经换图时不能覆盖用户选择")
        service.configure(enabled)
        try await settle(service)
        service.stop()
        let restarted = DesktopAtmosphereService(access: access, renderer: renderer, stateURL: state)
        restarted.configure(disabled)
        try await settle(restarted)
        precondition(access.images[display.id] == external && access.images[other.id] == source, "重启后仍应按原图恢复")
        restarted.stop()
        service.configure(enabled)
        try await settle(service)
        try await service.applyImage(url: source.url, to: display.id, fitMode: .center)
        service.configure(disabled)
        try await settle(service)
        precondition(access.images[display.id]?.url == source.url && access.images[display.id]?.options.fit == .center)
        let reads = access.reads
        let cpu = cpuSeconds()
        try await Task.sleep(for: .seconds(3))
        precondition(access.reads == reads, "空闲不能查询屏幕或壁纸")
        print(String(format: "独立桌面协调器：3 秒空闲 CPU %.2f%%，期间无轮询", (cpuSeconds() - cpu) / 3 * 100))
    }

    // checkCancellation：异步选择尚未生成完成时关闭，旧图片结果不能再应用。
    private static func checkCancellation(root: URL, renderer: DesktopWallpaperRenderer, source: DesktopImageSource, secondURL: URL, display: DesktopAtmosphereDisplay) async throws {
        let access = MemoryDesktopAccess()
        access.screens = [display]
        access.images = [display.id: source]
        let service = DesktopAtmosphereService(access: access, renderer: DelayedDesktopRenderer(renderer: renderer), stateURL: root.appendingPathComponent("cancel.json"))
        defer { service.stop() }
        service.configure(DesktopAtmosphereConfiguration(enabled: true, season: .spring, intensity: .standard))
        try await settle(service)
        let pending = Task { try await service.applyImage(url: secondURL, to: display.id, fitMode: .fill) }
        try await Task.sleep(for: .milliseconds(50))
        service.configure(DesktopAtmosphereConfiguration(enabled: false, season: .spring, intensity: .standard))
        try await settle(service)
        let result = await pending.result
        guard case .failure(let error) = result, error is CancellationError else { fatalError("过期应用必须取消") }
        precondition(access.images[display.id] == source, "关闭后旧合成不能覆盖原壁纸")
    }

    // checkCacheLimit：限制非活动生成缓存，并且保留正在显示的文件。
    private static func checkCacheLimit(root: URL, source: DesktopImageSource, display: DesktopAtmosphereDisplay) async throws {
        let directory = root.appendingPathComponent("limited")
        let renderer = DesktopWallpaperRenderer(directory: directory, maximumFiles: 2, maximumBytes: 10 * 1024 * 1024)
        let protected = try await renderer.render(source: source, display: display, season: .winter, intensity: .subtle)
        for season in WindowDecorationSeason.seasons { _ = try await renderer.render(source: source, display: display, season: season, intensity: .standard) }
        try await renderer.trim(protecting: [protected])
        let count = try FileManager.default.contentsOfDirectory(atPath: directory.path).count
        precondition(count <= 2)
        precondition(FileManager.default.fileExists(atPath: protected.path))
    }

    // settle：等待异步应用完成，有明确超时，不以固定等待假定生成成功。
    private static func settle(_ service: DesktopAtmosphereService) async throws {
        for _ in 0..<2000 {
            if !service.isUpdating {
                precondition(service.lastError == nil, service.lastError ?? "")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "DesktopAtmosphereChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: "桌面合成检查超时"])
    }

    // cpuSeconds：记录独立检查进程的累计 CPU 时间。
    private static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }

    // memoryBytes：采样独立检查进程驻留内存，不将此数据当作正式应用测量。
    private static func memoryBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}
