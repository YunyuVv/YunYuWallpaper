import Foundation // 基础能力
import Observation // @Observable

// LogLevel：日志级别
enum LogLevel: String, CaseIterable, Identifiable { // 日志级别枚举
    case debug = "调试" // 调试
    case info = "信息" // 信息
    case warning = "警告" // 警告
    case error = "错误" // 错误

    var id: String { rawValue } // 唯一标识

    var priority: Int { // 级别优先级（越大越严重）
        switch self {
        case .debug: return 0
        case .info: return 1
        case .warning: return 2
        case .error: return 3
        }
    }
}

// LogEntry：单条日志
struct LogEntry: Identifiable, Hashable { // 日志模型
    let id = UUID() // 唯一 ID
    let date: Date // 时间
    let level: LogLevel // 级别
    let message: String // 内容
}

// LogCenter：全局日志中心（内存保存）
@MainActor
@Observable
final class LogCenter { // 日志中心
    static let shared = LogCenter() // 单例
    private(set) var entries: [LogEntry] = [] // 日志列表
    private let maxCount = 2000 // 最大条数
    var minimumLevel: LogLevel = .debug { // 采集最低级别（默认 debug）
        didSet {
            UserDefaults.standard.set(minimumLevel.rawValue, forKey: "logMinimumLevel") // 持久化
        }
    }
    private let keepDays = 7 // 默认保留天数
    private let logFolderName = "Logs" // 日志文件夹名
    private let logFilePrefix = "wallpaper-" // 文件前缀
    private let logFileExtension = "log" // 文件后缀

    // log：写入日志（供外部调用）
    static func log(_ message: String, level: LogLevel = .info) { // 写入日志
        Task { @MainActor in // 切回主线程
            shared.append(message: message, level: level) // 写入内存
        }
    }

    // clear：清空日志
    func clear() { // 清空
        entries.removeAll() // 清空列表
    }

    private func append(message: String, level: LogLevel) { // 内部写入
        if level.priority < minimumLevel.priority { return } // 低于采集级别则忽略
        NSLog(message) // 同步到系统日志
        let entry = LogEntry(date: Date(), level: level, message: message) // 创建日志
        entries.insert(entry, at: 0) // 头插
        if entries.count > maxCount { // 超限
            entries.removeLast(entries.count - maxCount) // 删除多余
        }
        writeToFile(entry) // 写入文件
    }

    init() { // 初始化
        if let raw = UserDefaults.standard.string(forKey: "logMinimumLevel"),
           let level = LogLevel(rawValue: raw) {
            minimumLevel = level // 读取用户配置
        }
        purgeExpiredFiles() // 清理过期文件
    }

    func logDirectoryURL() -> URL { // 日志目录
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = base.appendingPathComponent("wallpaper", isDirectory: true)
            .appendingPathComponent(logFolderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    private func writeToFile(_ entry: LogEntry) { // 按天写文件
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: entry.date)
        let fileName = "\(logFilePrefix)\(day).\(logFileExtension)"
        let fileURL = logDirectoryURL().appendingPathComponent(fileName)
        let line = "[\(formattedDate(entry.date))] [\(entry.level.rawValue)] \(entry.message)\n"
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                    try? handle.close()
                }
            } else {
                try? data.write(to: fileURL, options: .atomic)
            }
        }
    }

    private func purgeExpiredFiles() { // 清理过期日志
        let folder = logDirectoryURL()
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let expireDate = Calendar.current.date(byAdding: .day, value: -keepDays, to: Date()) ?? Date.distantPast
        for file in files {
            let name = file.deletingPathExtension().lastPathComponent
            guard name.hasPrefix(logFilePrefix) else { continue }
            let dayString = name.replacingOccurrences(of: logFilePrefix, with: "")
            guard let day = formatter.date(from: dayString) else { continue }
            if day < expireDate {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func formattedDate(_ date: Date) -> String { // 格式化时间
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}
