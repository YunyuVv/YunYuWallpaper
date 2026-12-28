import AppKit // 静态绘图和缓存图片

// WindowScarfView：共享四季静态装饰的缓存图片和窗口内容保护，不创建动画或渲染计时器。
@MainActor
final class WindowScarfView: NSView {
    static let scarfImage = makeScarfImage()
    var season: WindowDecorationSeason = .winter {
        didSet {
            if season != oldValue { needsDisplay = true } // 只有实际季节变化才更新静态图像
        }
    }
    var placement: WindowScarfPlacement? {
        didSet {
            if placement != oldValue { needsDisplay = true } // 换边或保护区域变化时才重新绘制
        }
    }

    // init：围巾不参与键盘、鼠标和辅助功能焦点。
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    // init：静态装饰仅通过代码创建。
    required init?(coder: NSCoder) {
        return nil
    }

    // draw：四季共用镜像和保护区域，移动时复用缓存图片，不重新绘制图案。
    override func draw(_ dirtyRect: NSRect) {
        guard let placement, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: bounds.intersection(placement.visibleRect)) // 不遮挡系统菜单栏和 Dock
        let allowed = CGMutablePath()
        allowed.addRect(bounds)
        allowed.addRect(placement.protectedRect)
        context.addPath(allowed)
        context.clip(using: .evenOdd) // 保护区域内连阴影也完全裁掉
        if placement.side == .left {
            context.translateBy(x: bounds.width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        WindowDecorationArtwork.image(for: season).draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        context.restoreGState()
    }

    // makeScarfImage：一次绘制红色针织围巾、米白条纹和流苏，使用固定 2 倍分辨率缓存。
    private static func makeScarfImage() -> NSImage {
        let size = WindowScarfLayout.imageSize
        let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setShadow(offset: CGSize(width: 0, height: 1), blur: 2, color: NSColor.black.withAlphaComponent(0.16).cgColor)

        let shortTail = CGPath(roundedRect: CGRect(x: 113, y: 30, width: 21, height: 90), cornerWidth: 6, cornerHeight: 6, transform: nil)
        drawFabric(shortTail, context: context, base: NSColor(red: 0.56, green: 0.13, blue: 0.17, alpha: 1), stripes: [84, 92])
        drawFringe(x: 115, y: 116, count: 5, context: context)

        let longTail = CGMutablePath()
        longTail.move(to: CGPoint(x: 132, y: 26))
        longTail.addCurve(to: CGPoint(x: 158, y: 56), control1: CGPoint(x: 154, y: 23), control2: CGPoint(x: 163, y: 38))
        longTail.addLine(to: CGPoint(x: 154, y: 155))
        longTail.addQuadCurve(to: CGPoint(x: 131, y: 155), control: CGPoint(x: 142, y: 165))
        longTail.addLine(to: CGPoint(x: 133, y: 56))
        longTail.closeSubpath()
        drawFabric(longTail, context: context, base: NSColor(red: 0.73, green: 0.21, blue: 0.25, alpha: 1), stripes: [128, 139])
        drawFringe(x: 132, y: 155, count: 6, context: context)

        let collar = CGMutablePath()
        collar.move(to: CGPoint(x: 15, y: 16))
        collar.addCurve(to: CGPoint(x: 143, y: 22), control1: CGPoint(x: 50, y: 24), control2: CGPoint(x: 108, y: 7))
        collar.addQuadCurve(to: CGPoint(x: 145, y: 45), control: CGPoint(x: 162, y: 29))
        collar.addCurve(to: CGPoint(x: 14, y: 39), control1: CGPoint(x: 105, y: 34), control2: CGPoint(x: 50, y: 49))
        collar.addQuadCurve(to: CGPoint(x: 15, y: 16), control: CGPoint(x: 6, y: 28))
        drawFabric(collar, context: context, base: NSColor(red: 0.79, green: 0.26, blue: 0.29, alpha: 1), stripes: [])
        context.saveGState()
        context.addPath(collar)
        context.clip()
        context.setFillColor(NSColor(red: 0.98, green: 0.91, blue: 0.79, alpha: 0.92).cgColor)
        context.fill(CGRect(x: 25, y: 0, width: 5, height: 55))
        context.fill(CGRect(x: 35, y: 0, width: 3, height: 55))
        context.restoreGState()

        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    // drawFabric：在轮廓内部添加暗红描边、浅色横条和细小针织纹理。
    private static func drawFabric(_ path: CGPath, context: CGContext, base: NSColor, stripes: [CGFloat]) {
        context.setFillColor(base.cgColor)
        context.addPath(path)
        context.fillPath()
        context.saveGState()
        context.setShadow(offset: .zero, blur: 0)
        context.addPath(path)
        context.clip()
        context.setFillColor(NSColor(red: 0.98, green: 0.91, blue: 0.79, alpha: 0.95).cgColor)
        for y in stripes { context.fill(CGRect(x: 0, y: y, width: 168, height: 5)) }
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
        context.setLineWidth(0.7)
        for x in stride(from: CGFloat(10), through: 164, by: 4) {
            for y in stride(from: CGFloat(12), through: 164, by: 5) {
                context.move(to: CGPoint(x: x - 1, y: y))
                context.addLine(to: CGPoint(x: x, y: y + 2))
                context.addLine(to: CGPoint(x: x + 1, y: y))
            }
        }
        context.strokePath()
        context.restoreGState()
        context.setStrokeColor(NSColor(red: 0.37, green: 0.09, blue: 0.12, alpha: 0.55).cgColor)
        context.setLineWidth(0.7)
        context.addPath(path)
        context.strokePath()
    }

    // drawFringe：使用短圆线段绘制围巾末端流苏。
    private static func drawFringe(x: CGFloat, y: CGFloat, count: Int, context: CGContext) {
        context.saveGState()
        context.setLineCap(.round)
        context.setLineWidth(2)
        context.setStrokeColor(NSColor(red: 0.72, green: 0.2, blue: 0.24, alpha: 1).cgColor)
        for index in 0..<count {
            let position = x + CGFloat(index) * 3.7
            context.move(to: CGPoint(x: position, y: y))
            context.addLine(to: CGPoint(x: position - 0.8, y: y + 10 + CGFloat(index % 2) * 2))
        }
        context.strokePath()
        context.restoreGState()
    }
}
