import Foundation // 兼容原沙盒中的本应用数据

// LegacyAppData：macOS 取消沙盒后恢复本应用旧偏好，并继续使用旧数据库，原始文件不搬动。
enum LegacyAppData {
    private static let migrationKey = "windowScarfLegacyPreferencesRestored"

    // restorePreferences：在 AppStorage 初始化前补充缺失偏好，不覆盖已存在的新设置。
    static func restorePreferences(defaults: UserDefaults = .standard, bundleID: String? = Bundle.main.bundleIdentifier, home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              let bundleID, !defaults.bool(forKey: migrationKey) else { return }
        let file = containerDataURL(bundleID: bundleID, home: home)
            .appendingPathComponent("Library/Preferences/\(bundleID).plist")
        do {
            let data = try Data(contentsOf: file)
            guard let previous = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
            let current = defaults.persistentDomain(forName: bundleID) ?? [:]
            for (key, value) in previous where current[key] == nil {
                defaults.set(value, forKey: key)
            }
            defaults.set(true, forKey: migrationKey)
            NSLog("[数据兼容] 已恢复原沙盒的本应用偏好")
        } catch CocoaError.fileReadNoSuchFile {
            defaults.set(true, forKey: migrationKey) // 新安装没有旧偏好，不需要迁移
        } catch {
            NSLog("[数据兼容] 无法读取原沙盒偏好：%@", error.localizedDescription)
        }
    }

    // storeURL：新目录已有数据库时优先使用，否则复用原沙盒默认数据库及其 WAL 文件。
    static func storeURL(defaultURL: URL, bundleID: String? = Bundle.main.bundleIdentifier, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] == nil, let bundleID,
              !FileManager.default.fileExists(atPath: defaultURL.path) else { return defaultURL }
        let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        guard defaultURL.path.hasPrefix(support.path + "/") else { return defaultURL }
        let relativePath = String(defaultURL.path.dropFirst(support.path.count + 1))
        let legacySupport = containerDataURL(bundleID: bundleID, home: home).appendingPathComponent("Library/Application Support", isDirectory: true)
        let legacy = legacySupport.appendingPathComponent(relativePath)
        do {
            _ = try legacy.resourceValues(forKeys: [.isRegularFileKey])
            return legacy
        } catch CocoaError.fileReadNoSuchFile {
            return defaultURL
        } // 权限失败应向上传递，避免无声创建空素材库
    }

    // containerDataURL：只定位当前 bundle ID 对应的旧容器，不扫描其他应用数据。
    private static func containerDataURL(bundleID: String, home: URL) -> URL {
        home.appendingPathComponent("Library/Containers", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Data", isDirectory: true)
    }
}
