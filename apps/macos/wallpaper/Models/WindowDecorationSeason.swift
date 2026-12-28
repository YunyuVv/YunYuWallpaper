import Foundation // 季节解析和持久化偏好

// WindowDecorationSeason：窗口静态装饰的季节选项，自动模式按本地气象月份解析。
nonisolated enum WindowDecorationSeason: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic
    case spring
    case summer
    case autumn
    case winter

    static let seasons: [WindowDecorationSeason] = [.spring, .summer, .autumn, .winter]
    var id: String { rawValue }

    var title: String { // 页面中显示季节与装饰名称
        switch self {
        case .automatic: return "跟随季节"
        case .spring: return "春 · 樱花"
        case .summer: return "夏 · 风铃"
        case .autumn: return "秋 · 枫叶"
        case .winter: return "冬 · 围巾"
        }
    }

    var desktopTitle: String {
        switch self {
        case .automatic: return "跟随季节"
        case .spring: return "春 · 樱花"
        case .summer: return "夏 · 竹叶"
        case .autumn: return "秋 · 枫叶"
        case .winter: return "冬 · 霜花"
        }
    }

    var symbol: String {
        switch self {
        case .spring: return "camera.macro"
        case .summer: return "leaf"
        case .autumn: return "leaf.fill"
        case .winter: return "snowflake"
        case .automatic: return "leaf"
        }
    }

    // resolved：手动选择保持不变，自动按 3–5、6–8、9–11、12–2 月区分四季。
    func resolved(at date: Date = Date(), calendar: Calendar = .current) -> WindowDecorationSeason {
        guard self == .automatic else { return self }
        switch calendar.component(.month, from: date) {
        case 3...5: return .spring
        case 6...8: return .summer
        case 9...11: return .autumn
        default: return .winter
        }
    }

    // selection：兼容旧的季节偏好键，缺失或非法值使用自动模式。
    static func selection(in defaults: UserDefaults) -> WindowDecorationSeason {
        WindowDecorationSeason(rawValue: defaults.string(forKey: SeasonalAtmospherePreferences.seasonKey) ?? "") ?? .automatic
    }
}
