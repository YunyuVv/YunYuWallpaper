import SwiftUI
import ImageIO
import UniformTypeIdentifiers

// DesktopAtmospherePreview：展示实际合成器生成的静态示意壁纸，不读取或修改用户桌面。
struct DesktopAtmospherePreview: View {
    let season: WindowDecorationSeason
    let intensity: DesktopAtmosphereIntensity
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 12))
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.quaternary).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("\(season.desktopTitle)桌面氛围预览")
        .task(id: season.rawValue + intensity.rawValue) {
            do {
                let url = try await DesktopAtmospherePreviewRenderer.shared.preview(season: season, intensity: intensity)
                try Task.checkCancellation()
                image = NSImage(contentsOf: url)
            } catch is CancellationError { }
            catch { LogCenter.log("[桌面氛围] 预览生成失败：\(error.localizedDescription)", level: .warning) }
        }
    }
}

// DesktopAtmospherePreviewRenderer：小尺寸预览共用正式合成器，输入为内置示意风景。
actor DesktopAtmospherePreviewRenderer {
    static let shared = DesktopAtmospherePreviewRenderer()
    private let directory: URL
    private let renderer: DesktopWallpaperRenderer

    // init：预览缓存与正式壁纸缓存分开，避免影响正在显示的图片。
    init() {
        let name = Bundle.main.bundleIdentifier ?? "wallpaper"
        directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(name + "/SeasonalPreview", isDirectory: true)
        renderer = DesktopWallpaperRenderer(directory: directory)
    }

    // preview：一次生成示意背景，再按季节与强度复用实际绘图逻辑。
    func preview(season: WindowDecorationSeason, intensity: DesktopAtmosphereIntensity) async throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sourceURL = directory.appendingPathComponent("landscape.png")
        if !FileManager.default.fileExists(atPath: sourceURL.path) {
            let context = CGContext(data: nil, width: 1280, height: 720, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            let colors = [CGColor(red: 0.19, green: 0.28, blue: 0.31, alpha: 1), CGColor(red: 0.38, green: 0.53, blue: 0.56, alpha: 1)]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 720), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            for (height, tint) in [(CGFloat(190), CGColor(red: 0.19, green: 0.34, blue: 0.34, alpha: 1)), (110, CGColor(red: 0.12, green: 0.25, blue: 0.26, alpha: 1))] {
                context.move(to: .zero)
                context.addLine(to: CGPoint(x: 0, y: height))
                context.addCurve(to: CGPoint(x: 1280, y: height * 0.75), control1: CGPoint(x: 360, y: height + 220), control2: CGPoint(x: 820, y: height - 70))
                context.addLine(to: CGPoint(x: 1280, y: 0))
                context.closePath()
                context.setFillColor(tint)
                context.fillPath()
            }
            let destination = CGImageDestinationCreateWithURL(sourceURL as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(destination, context.makeImage()!, nil)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        }
        let source = DesktopImageSource(url: sourceURL, options: DesktopImageOptions(scaling: 1, allowsClipping: true, fit: .fill))
        let display = DesktopAtmosphereDisplay(id: "preview", size: CGSize(width: 960, height: 540), pixelSize: CGSize(width: 1280, height: 720), visibleRect: CGRect(x: 0, y: 24, width: 960, height: 492))
        let result = try await renderer.render(source: source, display: display, season: season, intensity: intensity)
        try await renderer.trim(protecting: [result])
        return result
    }
}
