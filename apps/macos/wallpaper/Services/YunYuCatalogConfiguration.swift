import Foundation
import Observation

/// 主窗口、收藏和设置共用同一个已确认的图库源。编辑中的文字不会触发请求。
@MainActor
@Observable
final class YunYuCatalogConfiguration {
    static let production = URL(string: "https://yunyuwallpaper.ideaflow.top")!
    private static let preference = "yunYuCatalogBaseURL"
    private let defaults: UserDefaults
    private(set) var service: YunYuCatalogService

    /// 未手动指定地址时保留调试环境变量及应用包的配置入口。
    static var initialURL: URL {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["YUNYU_CATALOG_URL"],
           let url = validated(raw) { return url }
        #endif
        if let raw = Bundle.main.object(forInfoDictionaryKey: "YunYuCatalogURL") as? String,
           let url = validated(raw), url.scheme == "https" { return url }
        return production
    }

    /// 测试可注入隔离偏好域；正式版忽略调试版保存的本机明文地址。
    init(defaults: UserDefaults = .standard, fallback: URL = initialURL) {
        self.defaults = defaults
        let address = defaults.string(forKey: Self.preference).flatMap { Self.validated($0) }
        service = YunYuCatalogService(base: address ?? fallback)
    }

    /// 允许输入纯域名，统一补全 HTTPS。仅 Debug 允许使用本机的 HTTP 服务。
    static func validated(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = value.contains("://") ? value : "https://" + value
        guard let url = YunYuCatalogService.endpoint(address) else { return nil }
        #if !DEBUG
        guard url.scheme == "https" else { return nil }
        #endif
        return url
    }

    /// 切换时终止旧会话的请求，按新地址重建页面，不删除其他图库的缓存和收藏。
    func save(_ raw: String) throws {
        guard let url = Self.validated(raw) else { throw YunYuError.invalidAddress }
        defaults.set(url.absoluteString, forKey: Self.preference)
        guard service.source != url.absoluteString else { return }
        service.cancelRequests()
        service = YunYuCatalogService(base: url)
    }
}
