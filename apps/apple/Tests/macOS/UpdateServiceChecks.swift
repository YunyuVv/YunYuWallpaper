import Foundation
@testable import wallpaper

/// 离线核对客户端判定、弹窗文案及实际构建产物，不启动应用或下载更新包。
@main
struct UpdateServiceChecks {
    /// 固定清单复现旧版误报，仓库清单另与本地构建对照，避免依赖线上发布进度。
    static func main() throws {
        /// 用相同的版本和最低要求区分新旧安装包，避免只按版本号屏蔽正常更新。
        func fixture(_ downloadURL: String) throws -> UpdateService.UpdatePayload {
            let data = Data(#"""
            {"latest":{"version":"1.2.4","build":10300,"title":"测试","notes":"","pub_date":"2026-03-02",
            "download_url":"\#(downloadURL)"},"minimum":{"version":"1.2.0","build":10200}}
            """#.utf8)
            return try JSONDecoder().decode(UpdateService.UpdatePayload.self, from: data)
        }
        let legacy = try fixture("https://github.com/Idea-flow/wallpaper/releases/download/v1.2.4/wallpaper-1.2.4.dmg")
        guard case .upToDate = UpdateService.evaluate(legacy, currentVersion: "1.0.0", currentBuild: "10300")
        else { fatalError("重构版不应提示安装旧版 wallpaper.app") }

        let payload = try fixture("https://github.com/YunyuVv/YunYuWallpaper/releases/download/v1.2.4/YunYuWallpaper-1.2.4.dmg")
        /// 未发现更新时两个入口都不应提供下载操作。
        func expectCurrent(_ version: String, _ build: String) {
            guard case .upToDate = UpdateService.evaluate(payload, currentVersion: version, currentBuild: build)
            else { fatalError("误报更新：\(version) (\(build))") }
        }
        expectCurrent("1.2.4", "1.2.4")
        expectCurrent("1.2.4", "10300")
        expectCurrent("1.2.4", "10301")
        expectCurrent("1.2.4", "")
        expectCurrent("1.2.4.0", "0")
        expectCurrent("1.2.10", "1")

        /// 校验最新版本、最低版本和两个入口共用的标题。
        func expectUpdate(_ version: String, _ build: String, mandatory: Bool, title: String) {
            let result = UpdateService.evaluate(payload, currentVersion: version, currentBuild: build)
            guard case let .updateAvailable(release, required) = result, required == mandatory
            else { fatalError("更新判断错误：\(version) (\(build))") }
            let alert = UpdateAlertItem.available(release, isMandatory: required, currentVersion: version)
            precondition(alert.title == title && alert.release?.build == 10300)
        }
        expectUpdate("1.2.4", "10299", mandatory: false, title: "1.2.4 有新构建 10300")
        expectUpdate("1.2.3", "1", mandatory: false, title: "发现新版本 1.2.4")
        expectUpdate("1.2.0", "10200", mandatory: false, title: "发现新版本 1.2.4")
        expectUpdate("1.2.0", "10199", mandatory: true, title: "发现新版本 1.2.4（需要更新）")
        expectUpdate("1.1.9", "99999", mandatory: true, title: "发现新版本 1.2.4（需要更新）")
        expectUpdate("1.0.0", "10300", mandatory: true, title: "发现新版本 1.2.4（需要更新）")

        let app = Bundle(path: CommandLine.arguments[1])
        guard let version = app?.infoDictionary?["CFBundleShortVersionString"] as? String,
              let build = app?.infoDictionary?["CFBundleVersion"] as? String, (Int(build) ?? 0) > 0
        else { fatalError("请检查应用版本和数字构建号") }
        let data = try Data(contentsOf: URL(fileURLWithPath: "../../version/version.json"))
        let feed = try JSONDecoder().decode(UpdateService.UpdatePayload.self, from: data)
        let result = UpdateService.evaluate(feed, currentVersion: version, currentBuild: build)
        print("离线更新检查通过，应用 \(version) (\(build))，仓库清单 \(feed.latest.version) (\(feed.latest.build))")
        switch result {
        case .upToDate: print("无需更新")
        case .updateAvailable(_, let required): print(required ? "需要更新" : "有可选更新")
        }
    }
}
