import SwiftUI

// DiscoveryLandscape：空素材库使用本地绘制的静态风景，不写入用户素材库。
struct DiscoveryLandscape: View {
    // Palette：主图、海岸和沙丘的固定色板。
    enum Palette { case sunset, ocean, desert }
    let palette: Palette

    private var colors: [Color] {
        let values: [String] = switch palette {
        case .sunset: ["#535BA1", "#F79486", "#FFDC99", "#D98383", "#945B80", "#533E71", "#282753", "#141936"]
        case .ocean: ["#17468B", "#57ABC9", "#F1EEDD", "#5CB4C8", "#287E9E", "#154772", "#102E58", "#0C1D3D"]
        case .desert: ["#993D48", "#F18C58", "#FFE3A6", "#E8A456", "#DE7838", "#B84828", "#7F2B27", "#38152A"]
        }
        return values.map(ThemeColor.color)
    }

    var body: some View {
        let tones = colors
        Canvas { context, size in
            let w = size.width, h = size.height
            let horizon = h * 0.64
            let sun = CGPoint(x: w * (palette == .ocean ? 0.36 : 0.70), y: h * 0.36)
            let radius = min(w, h) * 0.113
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: Array(tones.prefix(3))), startPoint: .zero, endPoint: CGPoint(x: 0, y: horizon)))
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [tones[2].opacity(0.88), tones[2].opacity(0)]), center: sun, startRadius: radius, endRadius: radius * 4))
            context.fill(Path(ellipseIn: CGRect(x: sun.x - radius, y: sun.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(Color(red: 1, green: 0.97, blue: 0.83)))
            for i in 0..<5 {
                if i == 3 && palette != .desert {
                    context.fill(Path(CGRect(x: 0, y: horizon, width: w, height: h - horizon)), with: .linearGradient(
                        Gradient(colors: [tones[2], tones[3], tones[5]]), startPoint: CGPoint(x: 0, y: horizon), endPoint: CGPoint(x: 0, y: h)))
                    for j in 0..<55 {
                        let y = horizon + CGFloat(j) * h * 0.005
                        let x = sun.x + sin(CGFloat(j) * 55) * radius * 0.6
                        let width = radius * (1.2 + cos(CGFloat(j) * 13))
                        context.fill(Path(CGRect(x: x - width / 2, y: y, width: width, height: 0.8)), with: .color(.white.opacity(0.34)))
                    }
                }
                let ridge = ridgePath(i, size: size)
                context.fill(ridge, with: .linearGradient(Gradient(colors: [tones[i + 3], tones[min(i + 4, 7)]]),
                                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            }
            if palette == .sunset {
                for i in 0..<7 {
                    let x = w * (0.39 + 0.028 * CGFloat(i)), y = h * (0.34 + 0.043 * sin(CGFloat(i) * 1.8))
                    let r = (0.012 + CGFloat(i % 3) * 0.005) * h
                    var bird = Path()
                    bird.move(to: CGPoint(x: x-r, y: y-r*0.42))
                    bird.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x-r*0.4, y: y-r*0.5))
                    bird.addQuadCurve(to: CGPoint(x: x+r, y: y-r*0.55), control: CGPoint(x: x+r*0.4, y: y-r*0.7))
                    context.stroke(bird, with: .color(tones[6]), lineWidth: 1.2)
                }
            }
        }
        .accessibilityHidden(true)
    }

    // ridgePath：固定的多尺度轮廓使远山逐层靠近，沙丘用更平缓的曲线。
    private func ridgePath(_ layer: Int, size: CGSize) -> Path {
        let phase = CGFloat(layer) * 1.72
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for n in 0...500 {
            let x = CGFloat(n) / 500
            let wave = sin(x * 7 + phase) * 0.07 + cos(x * 12 + phase) * 0.03
            var y = 0.43 + CGFloat(layer) * 0.10 + wave
            if palette != .desert {
                y += sin(x * 29 + phase) * 0.019 + cos(x * 61 + phase) * 0.012
                y += sin(x * 133 + phase) * 0.007 + cos(x * 257 + phase) * 0.004
                y += sin(x * 932 + phase) * 0.002
                if layer >= 3 { y += 0.26 - abs(x - 0.66) * 0.77 }
            }
            path.addLine(to: CGPoint(x: x * size.width, y: y * size.height))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }
}
