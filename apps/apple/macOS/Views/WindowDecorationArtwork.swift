import AppKit // 一次绘制和缓存四季装饰图片

// WindowDecorationArtwork：以原生矢量绘图生成樱花、风铃和枫叶，冬季复用围巾，每种图片最多生成一次。
@MainActor
enum WindowDecorationArtwork {
    private static var cache: [WindowDecorationSeason: NSImage] = [:]

    // image：懒加载当前需要的季节图像，所有窗口和配置预览共享缓存。
    static func image(for selection: WindowDecorationSeason) -> NSImage {
        let season = selection.resolved()
        if season == .winter { return WindowScarfView.scarfImage }
        if let image = cache[season] { return image }
        let image = makeImage { context in
            switch season {
            case .spring: drawSpring(in: context)
            case .summer: drawSummer(in: context)
            case .autumn: drawAutumn(in: context)
            default: break
            }
        }
        cache[season] = image
        return image
    }

    // makeImage：固定 2 倍分辨率透明位图，避免每次重绘重新创建绘图或 GPU 场景。
    private static func makeImage(draw: (CGContext) -> Void) -> NSImage {
        let size = WindowScarfLayout.imageSize
        let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setShadow(offset: CGSize(width: 0, height: 1), blur: 1.5, color: NSColor.black.withAlphaComponent(0.12).cgColor)
        draw(context)
        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        return image
    }

    // drawBranch：共用沿窗口上方与外缘伸展的细枝，图像落入内容区的部分仍由视图裁掉。
    private static func drawBranch(in context: CGContext, color: NSColor) {
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(3)
        context.move(to: CGPoint(x: 14, y: 29))
        context.addCurve(to: CGPoint(x: 147, y: 143), control1: CGPoint(x: 113, y: 13), control2: CGPoint(x: 150, y: 26))
        context.strokePath()
        context.setLineWidth(1.4)
        for (start, end) in [(CGPoint(x: 61, y: 25), CGPoint(x: 67, y: 12)),
                             (CGPoint(x: 109, y: 33), CGPoint(x: 114, y: 17)),
                             (CGPoint(x: 135, y: 60), CGPoint(x: 154, y: 55)),
                             (CGPoint(x: 145, y: 96), CGPoint(x: 129, y: 91)),
                             (CGPoint(x: 148, y: 125), CGPoint(x: 158, y: 136))] {
            context.move(to: start)
            context.addLine(to: end)
        }
        context.strokePath()
    }

    // drawSpring：用稀疏的粉白樱花和细枝保持轻盈，花枝沿窗口外缘自然垂落。
    private static func drawSpring(in context: CGContext) {
        drawBranch(in: context, color: NSColor(red: 0.45, green: 0.3, blue: 0.28, alpha: 1))
        for (point, radius) in [(CGPoint(x: 36, y: 26), CGFloat(9)),
                                (CGPoint(x: 68, y: 14), 10), (CGPoint(x: 91, y: 26), 8),
                                (CGPoint(x: 116, y: 21), 12), (CGPoint(x: 145, y: 39), 10),
                                (CGPoint(x: 152, y: 62), 8), (CGPoint(x: 131, y: 90), 10),
                                (CGPoint(x: 151, y: 116), 9), (CGPoint(x: 155, y: 141), 7)] {
            drawBlossom(at: point, radius: radius, in: context)
        }
        drawLeaf(at: CGPoint(x: 145, y: 76), angle: -0.5, size: CGSize(width: 9, height: 16), color: NSColor(red: 0.54, green: 0.66, blue: 0.42, alpha: 1), in: context)
    }

    // drawBlossom：五瓣樱花使用可重复的贝塞尔花瓣，中心点缀金色花蕊。
    private static func drawBlossom(at point: CGPoint, radius: CGFloat, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.setFillColor(NSColor(red: 1, green: 0.82, blue: 0.87, alpha: 1).cgColor)
        context.setStrokeColor(NSColor(red: 0.85, green: 0.52, blue: 0.61, alpha: 0.7).cgColor)
        context.setLineWidth(0.6)
        for _ in 0..<5 {
            context.move(to: .zero)
            context.addCurve(to: CGPoint(x: 0, y: -radius), control1: CGPoint(x: -radius * 0.7, y: -radius * 0.4), control2: CGPoint(x: -radius * 0.45, y: -radius * 1.25))
            context.addCurve(to: .zero, control1: CGPoint(x: radius * 0.45, y: -radius * 1.25), control2: CGPoint(x: radius * 0.7, y: -radius * 0.4))
            context.drawPath(using: .fillStroke)
            context.rotate(by: .pi * 2 / 5)
        }
        context.setFillColor(NSColor(red: 0.96, green: 0.68, blue: 0.33, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: -2, y: -2, width: 4, height: 4))
        context.restoreGState()
    }

    // drawSummer：上方绿叶配外侧玻璃风铃和蓝色短签，所有元素完全静止。
    private static func drawSummer(in context: CGContext) {
        context.setStrokeColor(NSColor(red: 0.28, green: 0.45, blue: 0.24, alpha: 1).cgColor)
        context.setLineWidth(2)
        context.move(to: CGPoint(x: 17, y: 29))
        context.addCurve(to: CGPoint(x: 143, y: 30), control1: CGPoint(x: 50, y: 16), control2: CGPoint(x: 111, y: 14))
        context.strokePath()
        for (point, angle) in [(CGPoint(x: 40, y: 20), CGFloat(-0.8)), (CGPoint(x: 67, y: 30), 0.6), (CGPoint(x: 92, y: 18), -0.65), (CGPoint(x: 116, y: 30), 0.7)] {
            drawLeaf(at: point, angle: angle, size: CGSize(width: 15, height: 27), color: NSColor(red: 0.29, green: 0.58, blue: 0.4, alpha: 1), in: context)
        }
        context.setStrokeColor(NSColor(red: 0.42, green: 0.5, blue: 0.46, alpha: 1).cgColor)
        context.setLineWidth(1)
        context.move(to: CGPoint(x: 145, y: 31))
        context.addLine(to: CGPoint(x: 145, y: 51))
        context.move(to: CGPoint(x: 145, y: 82))
        context.addLine(to: CGPoint(x: 145, y: 121))
        context.strokePath()
        let bell = CGMutablePath()
        bell.move(to: CGPoint(x: 124, y: 82))
        bell.addCurve(to: CGPoint(x: 164, y: 82), control1: CGPoint(x: 117, y: 39), control2: CGPoint(x: 170, y: 39))
        bell.addQuadCurve(to: CGPoint(x: 124, y: 82), control: CGPoint(x: 144, y: 90))
        context.setFillColor(NSColor(red: 0.7, green: 0.91, blue: 0.94, alpha: 0.87).cgColor)
        context.setStrokeColor(NSColor(red: 0.25, green: 0.56, blue: 0.63, alpha: 0.85).cgColor)
        context.addPath(bell)
        context.drawPath(using: .fillStroke)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.85).cgColor)
        context.setLineWidth(2)
        context.move(to: CGPoint(x: 133, y: 58))
        context.addQuadCurve(to: CGPoint(x: 130, y: 73), control: CGPoint(x: 128, y: 62))
        context.strokePath()
        context.setFillColor(NSColor(red: 0.25, green: 0.56, blue: 0.63, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: 142, y: 92, width: 6, height: 6))
        context.setFillColor(NSColor(red: 0.32, green: 0.63, blue: 0.78, alpha: 0.96).cgColor)
        context.addPath(CGPath(roundedRect: CGRect(x: 134, y: 119, width: 23, height: 45), cornerWidth: 2, cornerHeight: 2, transform: nil))
        context.fillPath()
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.4).cgColor)
        context.setLineWidth(0.8)
        for x in [CGFloat(141), 149] {
            context.move(to: CGPoint(x: x, y: 127))
            context.addLine(to: CGPoint(x: x, y: 155))
        }
        context.strokePath()
    }

    // drawLeaf：绘制流线叶形和细叶脉，夏季叶片以冷绿为主。
    private static func drawLeaf(at point: CGPoint, angle: CGFloat, size: CGSize, color: NSColor, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle)
        context.setFillColor(color.cgColor)
        context.move(to: CGPoint(x: 0, y: size.height / 2))
        context.addCurve(to: CGPoint(x: 0, y: -size.height / 2), control1: CGPoint(x: -size.width, y: 0), control2: CGPoint(x: -size.width / 2, y: -size.height / 2))
        context.addCurve(to: CGPoint(x: 0, y: size.height / 2), control1: CGPoint(x: size.width / 2, y: -size.height / 2), control2: CGPoint(x: size.width, y: 0))
        context.fillPath()
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.38).cgColor)
        context.setLineWidth(0.6)
        context.move(to: CGPoint(x: 0, y: -size.height / 2 + 2))
        context.addLine(to: CGPoint(x: 0, y: size.height / 2 - 2))
        context.strokePath()
        context.restoreGState()
    }

    // drawAutumn：沿外缘分布少量金黄和砖红枫叶，保留清晰轮廓和空白。
    private static func drawAutumn(in context: CGContext) {
        drawBranch(in: context, color: NSColor(red: 0.45, green: 0.28, blue: 0.17, alpha: 1))
        for (point, scale, angle, color) in [
            (CGPoint(x: 39, y: 24), CGFloat(0.7), CGFloat(-0.3), NSColor(red: 0.84, green: 0.48, blue: 0.2, alpha: 1)),
            (CGPoint(x: 76, y: 19), 0.9, 0.2, NSColor(red: 0.88, green: 0.63, blue: 0.24, alpha: 1)),
            (CGPoint(x: 115, y: 24), 0.8, -0.4, NSColor(red: 0.72, green: 0.31, blue: 0.2, alpha: 1)),
            (CGPoint(x: 148, y: 58), 0.85, 0.5, NSColor(red: 0.86, green: 0.47, blue: 0.2, alpha: 1)),
            (CGPoint(x: 135, y: 94), 0.75, -0.3, NSColor(red: 0.77, green: 0.35, blue: 0.21, alpha: 1)),
            (CGPoint(x: 150, y: 135), 0.85, 0.35, NSColor(red: 0.87, green: 0.59, blue: 0.22, alpha: 1))
        ] {
            drawMapleLeaf(at: point, scale: scale, angle: angle, color: color, in: context)
        }
    }

    // drawMapleLeaf：使用五个尖叶瓣和浅色叶脉形成可识别的静态枫叶。
    private static func drawMapleLeaf(at point: CGPoint, scale: CGFloat, angle: CGFloat, color: NSColor, in context: CGContext) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.rotate(by: angle)
        context.scaleBy(x: scale, y: scale)
        let points = [CGPoint(x: 0, y: -20), CGPoint(x: 5, y: -9), CGPoint(x: 12, y: -15), CGPoint(x: 11, y: -4), CGPoint(x: 20, y: -7), CGPoint(x: 16, y: 5), CGPoint(x: 20, y: 8), CGPoint(x: 7, y: 11), CGPoint(x: 0, y: 16), CGPoint(x: -7, y: 11), CGPoint(x: -20, y: 8), CGPoint(x: -16, y: 5), CGPoint(x: -20, y: -7), CGPoint(x: -11, y: -4), CGPoint(x: -12, y: -15), CGPoint(x: -5, y: -9)]
        context.addLines(between: points)
        context.closePath()
        context.setFillColor(color.cgColor)
        context.setStrokeColor(NSColor(red: 0.47, green: 0.26, blue: 0.16, alpha: 0.5).cgColor)
        context.setLineWidth(0.7)
        context.drawPath(using: .fillStroke)
        context.setStrokeColor(NSColor(red: 1, green: 0.86, blue: 0.55, alpha: 0.7).cgColor)
        for end in [CGPoint(x: 0, y: -16), CGPoint(x: 12, y: -11), CGPoint(x: -12, y: -11), CGPoint(x: 15, y: 5), CGPoint(x: -15, y: 5)] {
            context.move(to: CGPoint(x: 0, y: 14))
            context.addLine(to: end)
        }
        context.strokePath()
        context.restoreGState()
    }
}
