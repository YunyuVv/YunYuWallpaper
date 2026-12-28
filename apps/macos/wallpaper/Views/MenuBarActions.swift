import AppKit // 使用 AppKit
import Foundation // 使用 Foundation
import SwiftData // 使用 SwiftData
import UniformTypeIdentifiers

// MenuBarActions：菜单栏动作集合（模块化）
enum MenuBarActions { // 枚举作为命名空间
    static func showMainWindow() { // 显示主窗口
        LogCenter.log("[菜单栏] 显示主窗口") // 日志
        WindowManager.showMainWindow()
    } // 结束

    static func quitApp() { // 退出应用
        LogCenter.log("[菜单栏] 退出应用") // 日志
        NSApp.terminate(nil) // 退出
    } // 结束

    static func stopVideoWallpaper() { // 停止视频壁纸
        LogCenter.log("[菜单栏] 停止视频壁纸") // 日志
        VideoWallpaperService.shared.stopAll() // 停止播放
    } // 结束

    static func pauseVideoWallpaper() { // 暂停视频壁纸
        LogCenter.log("[菜单栏] 暂停视频壁纸") // 日志
        VideoWallpaperService.shared.pauseAll()
    }

    static func resumeVideoWallpaper() { // 恢复视频壁纸
        LogCenter.log("[菜单栏] 恢复视频壁纸") // 日志
        VideoWallpaperService.shared.resumeAll()
    }

    static func importMedia(in context: ModelContext) { // 导入素材
        LogCenter.log("[菜单栏] 打开导入面板") // 日志
        NSApp.activate(ignoringOtherApps: true) // 激活应用
        showMainWindow() // 打开主窗口
        let panel = NSOpenPanel() // 创建面板
        panel.canChooseFiles = true // 可选文件
        panel.canChooseDirectories = false // 不选目录
        panel.allowsMultipleSelection = true // 允许多选
        panel.allowedContentTypes = [.image, .movie] // 允许图片和视频
        if let window = NSApp.keyWindow ?? WindowManager.mainWindow() { // 有主窗口
            panel.beginSheetModal(for: window) { response in
                handlePanelResponse(response, panel: panel, context: context)
            }
        } else { // 无窗口时直接弹出
            let result = panel.runModal() // 显示面板
            handlePanelResponse(result, panel: panel, context: context)
        }
    } // 结束

    private static func handlePanelResponse(_ response: NSApplication.ModalResponse, panel: NSOpenPanel, context: ModelContext) {
        if response == .OK { // 用户确认
            let urls = panel.urls // 获取选择
            LogCenter.log("[菜单栏] 选择文件数量：\(urls.count)") // 日志
            Task { @MainActor in // 导入与数据库访问始终留在主 actor
                for url in urls { // 遍历导入
                    do { // 捕获错误
                        let result = try await MediaImportService.importMedia(from: url) // 等待导入
                        context.insert(result.item) // 保存
                        LogCenter.log("[菜单栏] 导入成功：\(url.lastPathComponent)") // 成功日志
                    } catch { // 导入失败
                        LogCenter.log("[菜单栏] 导入失败：\(url.lastPathComponent) \(error.localizedDescription)", level: .error) // 失败日志
                    } // 结束
                } // 结束
                try? context.save() // 全部导入结束后保存
            }
        } else { // 用户取消
            LogCenter.log("[菜单栏] 导入取消") // 日志
        } // 结束
    }

    // applyRandomWallpaper：菜单动作启动异步应用，数据库访问仍在主 actor。
    static func applyRandomWallpaper(in context: ModelContext) {
        Task { @MainActor in await performRandomWallpaper(in: context) }
    }

    // performRandomWallpaper：等待合成和系统应用成功，安全访问在期间保持有效。
    private static func performRandomWallpaper(in context: ModelContext) async {
        do { // 捕获错误
            let items = try context.fetch(FetchDescriptor<MediaItem>()) // 获取素材
            guard let item = items.randomElement() else { // 无素材
                LogCenter.log("[菜单栏] 随机壁纸失败：素材库为空", level: .warning) // 日志
                return // 结束
            }
            LogCenter.log("[菜单栏] 随机选择：\(item.fileURL.lastPathComponent)") // 日志
            if item.type == .image { // 图片
                VideoWallpaperService.shared.stopAll() // 停止视频壁纸
                let token = try MediaAccessService.beginAccess(for: item)
                defer { token.stopAccess() }
                try await WallpaperService.applyImage(url: token.url, to: nil, fitMode: .fill)
                LogCenter.log("[菜单栏] 随机图片已应用") // 成功日志
                CurrentWallpaperStore.shared.setCurrent(item: item) // 标记当前壁纸
            } else if item.type == .video { // 视频
                try VideoWallpaperService.shared.applyVideo(item: item, fitMode: .fill, screenID: nil) // 应用视频
                LogCenter.log("[菜单栏] 随机视频已应用") // 成功日志
            } else { // 其他类型
                LogCenter.log("[菜单栏] 随机壁纸失败：不支持的素材类型", level: .warning) // 日志
            }
        } catch { // 失败处理
            if error is CancellationError { return }
            LogCenter.log("[菜单栏] 随机壁纸失败：\(error.localizedDescription)", level: .error) // 日志
        }
    }

    // 上一张/下一张 已移除
} // 结束
