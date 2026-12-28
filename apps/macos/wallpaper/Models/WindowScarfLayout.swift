import Foundation // 窗口坐标和布局
import CoreGraphics // CGRect 的坐标运算

// SeasonalAtmospherePreferences：沿用旧版总开关键，升级后无需重新设置开关。
nonisolated enum SeasonalAtmospherePreferences {
    static let enabledKey = "seasonalAtmosphereEnabled"
    static let seasonKey = "seasonalAtmosphereSeason" // 兼容第一版已经保存的季节设置
}

// WindowScarfSide：表示围巾挂在窗口的哪一侧，左侧通过镜像复用同一张缓存图片。
enum WindowScarfSide: Equatable {
    case right
    case left
}

// WindowScarfPlacement：保存装饰位置及局部裁剪范围，保证窗口内部和菜单栏区域不出现装饰像素。
struct WindowScarfPlacement: Equatable {
    let frame: CGRect
    let side: WindowScarfSide
    let protectedRect: CGRect // 窗口内容保护区域，使用装饰视图局部坐标
    let visibleRect: CGRect // 屏幕可用区域，使用装饰视图局部坐标
}

// WindowScarfLayout：负责辅助功能坐标转换和围巾定位，不依赖窗口服务，便于覆盖多屏边界。
enum WindowScarfLayout {
    static let imageSize = CGSize(width: 168, height: 180)

    // appKitFrame：AX 以主屏左上角为原点，AppKit 以主屏左下角为原点，副屏可含负坐标。
    static func appKitFrame(from accessibilityFrame: CGRect, mainScreenTop: CGFloat) -> CGRect {
        CGRect(x: accessibilityFrame.minX, y: mainScreenTop - accessibilityFrame.maxY, width: accessibilityFrame.width, height: accessibilityFrame.height)
    }

    // decorationFrame：提供布局位置，渲染时应同时使用 placement 中的裁剪信息。
    static func decorationFrame(for window: CGRect, screens: [CGRect]) -> CGRect? {
        placement(for: window, screens: screens)?.frame
    }

    // placement：优先右侧外缘，右侧空间不足时换到左侧；两侧都放不下就隐藏，不向窗口内挤压。
    static func placement(for window: CGRect, screens: [CGRect]) -> WindowScarfPlacement? {
        guard window.minX.isFinite, window.minY.isFinite, window.width.isFinite, window.height.isFinite,
              window.width >= 260, window.height >= 140 else { return nil }
        let gap: CGFloat = 1 // 更贴近窗口边缘，内容区仍保留透明保护
        let cornerX: CGFloat = 114 // 将围巾垂挂内缘对齐到窗口外侧
        for side in [WindowScarfSide.right, .left] {
            for screen in screens where screen.intersects(window) {
                let x = side == .right ? window.maxX - cornerX + gap : window.minX - (imageSize.width - cornerX) - gap
                let top = min(window.maxY + 42 + gap, screen.maxY) // 横段下移贴近窗口，菜单栏附近仍裁剪
                let frame = CGRect(x: x, y: top - imageSize.height, width: imageSize.width, height: imageSize.height)
                let hangingStrip = CGRect(x: side == .right ? window.maxX + gap : frame.minX, y: frame.minY + 8, width: imageSize.width - cornerX, height: imageSize.height - 8)
                guard screen.contains(hangingStrip) else { continue } // 不把围巾移入窗口或切到屏幕外
                return WindowScarfPlacement(
                    frame: frame,
                    side: side,
                    protectedRect: window.insetBy(dx: -gap, dy: -gap).offsetBy(dx: -frame.minX, dy: -frame.minY),
                    visibleRect: screen.offsetBy(dx: -frame.minX, dy: -frame.minY)
                )
            }
        }
        return nil
    }
}
