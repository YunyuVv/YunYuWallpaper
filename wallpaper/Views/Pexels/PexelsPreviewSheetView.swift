import AVKit // 视频预览
import AppKit // NSWorkspace
import SwiftUI // SwiftUI

// PexelsPreviewSheetView：Pexels 预览弹窗
struct PexelsPreviewSheetView: View { // 预览页面
    let item: PexelsMediaItem // 预览数据
    let apiKey: String // API Key（用于鉴权拉取原图）
    let onSave: () -> Void // 保存回调
    let onClose: () -> Void // 关闭回调

    @State private var player: AVPlayer? // 视频播放器
    @State private var loopObserver: NSObjectProtocol? // 循环监听器
    @State private var authorizedImage: NSImage? // 鉴权加载后的图片
    @State private var imageLoadFailed = false // 原图加载失败标记

    var body: some View { // 主体
        ZStack(alignment: .bottom) { // 背景 + 信息栏
            Color.black.ignoresSafeArea() // 黑色背景

            previewContent // 预览内容
                .frame(maxWidth: .infinity, maxHeight: .infinity) // 充满弹窗

            infoBar // 底部信息条
        }
        .onDisappear { // 退出时停播
            player?.pause() // 暂停
            player = nil // 释放
            if let loopObserver { // 移除循环监听
                NotificationCenter.default.removeObserver(loopObserver) // 移除观察者
                self.loopObserver = nil // 清空引用
            }
        }
        .task(id: item.id) { // 切换素材时重置并加载
            await loadAuthorizedImageIfNeeded() // 鉴权拉图
        }
    }

    @ViewBuilder
    private var previewContent: some View { // 预览内容
        switch item.kind { // 按类型展示
        case .image:
            Group {
                if let authorizedImage { // 鉴权原图加载成功
                    Image(nsImage: authorizedImage) // 显示原图
                        .resizable() // 可缩放
                        .scaledToFit() // 适配显示
                } else if imageLoadFailed { // 原图失败则回退缩略图
                    AsyncImage(url: item.previewURL) { phase in // 回退预览图
                        switch phase { // 状态分支
                        case .empty:
                            ProgressView() // 加载中
                                .controlSize(.large)
                                .tint(.white)
                        case .success(let image):
                            image
                                .resizable() // 可缩放
                                .scaledToFit() // 适配显示
                        case .failure:
                            Text("图片加载失败") // 最终失败提示
                                .foregroundStyle(.white)
                        @unknown default:
                            EmptyView() // 兜底
                        }
                    }
                } else { // 正在拉取原图
                    ProgressView() // 加载中
                        .controlSize(.large)
                        .tint(.white)
                }
            }
        case .video:
            VideoPlayer(player: player) // 视频播放器
                .onAppear { // 初始化播放
                    if player == nil { // 首次创建
                        let avPlayer = AVPlayer(url: item.downloadURL) // 创建播放器
                        avPlayer.isMuted = true // 默认静音
                        avPlayer.play() // 自动播放
                        player = avPlayer // 保存引用
                        loopObserver = NotificationCenter.default.addObserver( // 循环播放
                            forName: .AVPlayerItemDidPlayToEndTime,
                            object: avPlayer.currentItem,
                            queue: .main
                        ) { _ in
                            avPlayer.seek(to: .zero) // 回到开头
                            avPlayer.play() // 继续播放
                        }
                    }
                }
        }
    }

    private func loadAuthorizedImageIfNeeded() async { // 鉴权加载图片
        guard item.kind == .image else { return } // 仅图片需要
        authorizedImage = nil // 重置图片
        imageLoadFailed = false // 重置失败标记
        LogCenter.log("[Pexels] 预览开始加载原图：\(item.title)") // 日志
        do {
            let data = try await PexelsWallpaperService.downloadData(from: item.downloadURL, apiKey: apiKey) // 带鉴权下载
            guard let image = NSImage(data: data) else { // 数据解码失败
                imageLoadFailed = true // 标记失败
                LogCenter.log("[Pexels] 预览原图解码失败，回退预览图：\(item.title)", level: .warning) // 日志
                return
            }
            authorizedImage = image // 赋值
            LogCenter.log("[Pexels] 预览原图加载成功：\(item.title)") // 日志
        } catch {
            imageLoadFailed = true // 标记失败
            LogCenter.log("[Pexels] 预览原图加载失败，回退预览图：\(error.localizedDescription)", level: .warning) // 日志
        }
    }

    private var infoBar: some View { // 底部信息栏
        VStack(alignment: .leading, spacing: 10) {
            Text(item.title) // 标题
                .font(.headline) // 字号
                .foregroundStyle(.white) // 白字
                .lineLimit(1) // 单行
            HStack(spacing: 12) { // 元信息
                Label(item.kind.displayName, systemImage: item.kind == .video ? "film" : "photo") // 类型
                    .foregroundStyle(.white.opacity(0.9))
                Text(item.resolutionText) // 分辨率
                    .foregroundStyle(.white.opacity(0.9))
                if let duration = item.durationText { // 视频时长
                    Text(duration) // 时长文本
                        .foregroundStyle(.white.opacity(0.9))
                }
                Text("作者：\(item.author)") // 作者
                    .foregroundStyle(.white.opacity(0.9))
                Spacer() // 占位
                Button("打开来源") { // 来源链接
                    NSWorkspace.shared.open(item.detailURL) // 浏览器打开
                }
                .buttonStyle(.bordered)
                Button("保存到素材库") { // 保存
                    onSave() // 回调保存
                }
                .buttonStyle(.borderedProminent)
                Button("关闭") { // 关闭
                    onClose() // 回调关闭
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(16) // 内边距
        .background(.black.opacity(0.55)) // 半透明背景
    }
}
