import CoreGraphics

// DesktopSeasonArtwork：在桌面左下方绘制少量季节图案，留出图标、菜单栏及 Dock 的主要区域。
nonisolated enum DesktopSeasonArtwork {
    // draw：坐标使用屏幕点尺寸，图案大小有上限，不随 4K/5K 分辨率无限放大。
    static func draw(in context: CGContext, display: DesktopAtmosphereDisplay, season: WindowDecorationSeason, intensity: DesktopAtmosphereIntensity) {
        let visible = display.visibleRect.intersection(CGRect(origin: .zero, size: display.size))
        guard visible.width > 200, visible.height > 120 else { return }
        context.saveGState()
        context.clip(to: visible.insetBy(dx: 16, dy: 12))
        context.translateBy(x: visible.minX + 28, y: visible.minY + 24)
        let scale = min(1, visible.width / 900)
        context.scaleBy(x: scale, y: scale)
        context.setAlpha(intensity.opacity)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch season {
        case .spring: spring(in: context)
        case .summer: summer(in: context)
        case .autumn: autumn(in: context)
        case .winter: winter(in: context)
        case .automatic: break
        }
        context.restoreGState()
    }

    // color：创建与系统主题无关的固定季节颜色，后台绘图不访问 NSColor。
    private static func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(red: r, green: g, blue: b, alpha: a)
    }

    // branch：绘制沿桌面底部缓慢伸展的细枝。
    private static func branch(in c: CGContext, tint: CGColor) {
        c.setStrokeColor(tint)
        c.setLineWidth(1.7)
        c.move(to: CGPoint(x: 0, y: 4))
        c.addCurve(to: CGPoint(x: 268, y: 65), control1: CGPoint(x: 90, y: 7), control2: CGPoint(x: 176, y: 53))
        c.strokePath()
    }

    // spring：稀疏樱花及两枚花瓣，不形成遮盖桌面的大片色块。
    private static func spring(in c: CGContext) {
        branch(in: c, tint: color(0.6, 0.42, 0.4))
        for (x, y, radius) in [(CGFloat(39), CGFloat(11), CGFloat(8)), (94, 27, 10), (148, 44, 8), (207, 57, 11), (261, 64, 7)] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            c.setFillColor(color(1, 0.7, 0.79))
            c.setStrokeColor(color(0.88, 0.51, 0.62))
            c.setLineWidth(0.5)
            for _ in 0..<5 {
                c.addEllipse(in: CGRect(x: -radius * 0.4, y: 0, width: radius * 0.8, height: radius))
                c.drawPath(using: .fillStroke)
                c.rotate(by: .pi * 2 / 5)
            }
            c.setFillColor(color(1, 0.85, 0.55))
            c.fillEllipse(in: CGRect(x: -1.6, y: -1.6, width: 3.2, height: 3.2))
            c.restoreGState()
        }
        c.setFillColor(color(1, 0.76, 0.83))
        c.fillEllipse(in: CGRect(x: 289, y: 12, width: 5, height: 9))
        c.fillEllipse(in: CGRect(x: 318, y: 32, width: 4, height: 8))
    }

    // summer：细竹枝配少量长叶，以清爽绿意替代悬挂物。
    private static func summer(in c: CGContext) {
        branch(in: c, tint: color(0.28, 0.48, 0.36))
        for (x, y, angle) in [(CGFloat(48), CGFloat(12), CGFloat(0.6)), (94, 28, -0.5), (148, 44, 0.5), (197, 54, -0.45), (249, 62, 0.55)] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            c.rotate(by: angle)
            c.setFillColor(color(0.28, 0.64, 0.49))
            c.move(to: .zero)
            c.addCurve(to: CGPoint(x: 56, y: 17), control1: CGPoint(x: 19, y: 28), control2: CGPoint(x: 42, y: 23))
            c.addQuadCurve(to: .zero, control: CGPoint(x: 27, y: -2))
            c.fillPath()
            c.setStrokeColor(color(0.69, 0.85, 0.71))
            c.setLineWidth(0.5)
            c.move(to: .zero)
            c.addLine(to: CGPoint(x: 48, y: 15))
            c.strokePath()
            c.restoreGState()
        }
    }

    // autumn：三枚暖色枫叶分布在底边，只提供少量季节提示。
    private static func autumn(in c: CGContext) {
        for (x, y, angle, tint) in [(CGFloat(45), CGFloat(24), CGFloat(-0.2), color(0.93, 0.56, 0.22)), (126, 42, 0.35, color(0.76, 0.34, 0.23)), (235, 17, -0.55, color(0.94, 0.69, 0.3))] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            c.rotate(by: angle)
            c.addLines(between: [CGPoint(x: 0, y: 25), CGPoint(x: 6, y: 12), CGPoint(x: 15, y: 20), CGPoint(x: 13, y: 5), CGPoint(x: 25, y: 9), CGPoint(x: 18, y: -5), CGPoint(x: 8, y: -9), CGPoint(x: 0, y: -17), CGPoint(x: -8, y: -9), CGPoint(x: -18, y: -5), CGPoint(x: -25, y: 9), CGPoint(x: -13, y: 5), CGPoint(x: -15, y: 20), CGPoint(x: -6, y: 12)])
            c.closePath()
            c.setFillColor(tint)
            c.fillPath()
            c.setStrokeColor(color(1, 0.86, 0.62))
            c.setLineWidth(0.8)
            for end in [CGPoint(x: 0, y: 20), CGPoint(x: 17, y: 8), CGPoint(x: -17, y: 8)] {
                c.move(to: CGPoint(x: 0, y: -17))
                c.addLine(to: end)
            }
            c.strokePath()
            c.restoreGState()
        }
    }

    // winter：少量细白霜花，保持背景可见，不模拟飘雪。
    private static func winter(in c: CGContext) {
        c.setStrokeColor(color(0.79, 0.9, 0.99))
        c.setLineWidth(1)
        for (x, y, radius) in [(CGFloat(36), CGFloat(25), CGFloat(22)), (122, 39, 15), (229, 18, 18)] {
            c.saveGState()
            c.translateBy(x: x, y: y)
            for _ in 0..<6 {
                c.move(to: .zero)
                c.addLine(to: CGPoint(x: 0, y: radius))
                for fraction in [CGFloat(0.5), 0.75] {
                    let height = radius * fraction
                    c.move(to: CGPoint(x: -radius * 0.2, y: height - radius * 0.16))
                    c.addLine(to: CGPoint(x: 0, y: height))
                    c.addLine(to: CGPoint(x: radius * 0.2, y: height - radius * 0.16))
                }
                c.strokePath()
                c.rotate(by: .pi / 3)
            }
            c.restoreGState()
        }
    }
}
