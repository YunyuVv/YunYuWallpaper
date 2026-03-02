import Foundation // 基础能力

// PexelsWallpaperService：Pexels 接口服务
struct PexelsWallpaperService { // 服务结构体
    private static let host = "api.pexels.com" // API 主机

    // fetchMedia：拉取图片/视频列表
    static func fetchMedia( // 拉取方法
        apiKey: String, // API Key
        query: String, // 搜索词
        page: Int, // 页码
        perPage: Int, // 每页数量
        filter: PexelsMediaFilter, // 类型过滤
        orientation: PexelsOrientation, // 方向
        prefer4K: Bool // 是否优先高分辨率
    ) async throws -> [PexelsMediaItem] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines) // 清理搜索词
        if apiKey.isEmpty { // Key 为空
            throw NSError(domain: "Pexels", code: 401, userInfo: [NSLocalizedDescriptionKey: "请先填写 Pexels API Key"]) // 错误
        }

        var items: [PexelsMediaItem] = [] // 合并结果
        let targetCount = max(perPage, 1) // 目标总数（至少 1）
        let perTypeCount = filter == .all ? max(Int(ceil(Double(targetCount) / 2.0)), 1) : targetCount // 全部时拆分

        if filter == .all || filter == .image { // 拉取图片
            let photos = try await fetchPhotos( // 请求图片
                apiKey: apiKey,
                query: trimmedQuery,
                page: page,
                perPage: perTypeCount,
                orientation: orientation,
                prefer4K: prefer4K
            )
            items.append(contentsOf: photos) // 合并图片
        }
        if filter == .all || filter == .video { // 拉取视频
            let videos = try await fetchVideos( // 请求视频
                apiKey: apiKey,
                query: trimmedQuery,
                page: page,
                perPage: perTypeCount,
                orientation: orientation,
                prefer4K: prefer4K
            )
            items.append(contentsOf: videos) // 合并视频
        }
        let sorted = items.sorted(by: { $0.id < $1.id }) // 稳定排序
        if sorted.count <= targetCount { // 未超过目标数量
            return sorted
        }
        return Array(sorted.prefix(targetCount)) // 超过则裁剪
    }

    // downloadData：下载媒体数据
    static func downloadData(from url: URL, apiKey: String) async throws -> Data { // 下载方法
        var request = URLRequest(url: url) // 创建请求
        request.setValue(apiKey, forHTTPHeaderField: "Authorization") // 鉴权头
        let (data, response) = try await URLSession.shared.data(for: request) // 发起请求
        try validateHTTP(response) // 校验响应
        return data // 返回数据
    }

    // downloadToTempFile：带进度回调的流式下载
    static func downloadToTempFile( // 下载方法
        from url: URL, // 下载地址
        apiKey: String, // API Key
        fileName: String, // 文件名
        onProgress: @escaping (Double) -> Void // 进度回调（0...1）
    ) async throws -> URL {
        var request = URLRequest(url: url) // 创建请求
        request.setValue(apiKey, forHTTPHeaderField: "Authorization") // 鉴权头
        let (bytes, response) = try await URLSession.shared.bytes(for: request) // 按字节流下载
        try validateHTTP(response) // 校验响应

        let expectedBytes = max(response.expectedContentLength, 0) // 期望大小
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName) // 临时文件
        try? FileManager.default.removeItem(at: tempURL) // 清理旧文件
        FileManager.default.createFile(atPath: tempURL.path, contents: nil) // 创建空文件
        let handle = try FileHandle(forWritingTo: tempURL) // 写句柄
        defer { try? handle.close() } // 结束关闭

        var receivedBytes: Int64 = 0 // 已接收字节
        var buffer: [UInt8] = [] // 临时缓冲区
        buffer.reserveCapacity(64 * 1024) // 预分配 64KB 缓冲
        for try await byte in bytes { // 按字节读取
            buffer.append(byte) // 写入缓冲
            receivedBytes += 1 // 累积字节

            if buffer.count >= 64 * 1024 { // 达到块大小就落盘
                handle.write(Data(buffer)) // 批量写入文件
                buffer.removeAll(keepingCapacity: true) // 清空并复用容量
            }

            if expectedBytes > 0, receivedBytes % Int64(64 * 1024) == 0 { // 每 64KB 回调一次
                let progress = min(max(Double(receivedBytes) / Double(expectedBytes), 0), 1) // 限制范围
                await MainActor.run { onProgress(progress) } // 回调进度
            }
        }
        if !buffer.isEmpty { // 写入尾部残留字节
            handle.write(Data(buffer)) // 追加到文件
        }
        await MainActor.run { onProgress(1) } // 下载完成
        return tempURL // 返回文件路径
    }

    // MARK: - Photos

    private static func fetchPhotos( // 拉取图片
        apiKey: String,
        query: String,
        page: Int,
        perPage: Int,
        orientation: PexelsOrientation,
        prefer4K: Bool
    ) async throws -> [PexelsMediaItem] {
        let url = buildPhotoURL( // 构建 URL
            query: query,
            page: page,
            perPage: perPage,
            orientation: orientation
        )
        LogCenter.log("[Pexels] 图片请求URL：\(url.absoluteString)", level: .debug) // 日志
        let data = try await sendRequest(url: url, apiKey: apiKey) // 发起请求
        let decoded = try JSONDecoder().decode(PexelsPhotoResponse.self, from: data) // 解析
        return decoded.photos.map { photo in // 映射模型
            let title = photo.alt?.isEmpty == false ? (photo.alt ?? "") : "Pexels 图片 \(photo.id)" // 标题
            let downloadURL = selectPhotoDownloadURL(photo: photo, prefer4K: prefer4K) // 下载地址
            return PexelsMediaItem( // 统一模型
                id: "photo_\(photo.id)", // 唯一 ID
                kind: .image, // 类型
                title: title, // 标题
                author: photo.photographer, // 作者
                detailURL: URL(string: photo.url) ?? downloadURL, // 详情链接
                previewURL: photo.src.large, // 预览图
                downloadURL: downloadURL, // 下载图
                width: photo.width, // 宽度
                height: photo.height, // 高度
                duration: nil, // 图片无时长
                sourceID: photo.id, // 来源 ID
                previewAspectRatio: nil // 图片不需要单独比例
            )
        }
    }

    private static func buildPhotoURL( // 构建图片接口
        query: String,
        page: Int,
        perPage: Int,
        orientation: PexelsOrientation
    ) -> URL {
        var components = URLComponents() // URL 组件
        components.scheme = "https" // 协议
        components.host = host // 主机
        components.path = "/v1/search" // 使用搜索接口
        var queryItems: [URLQueryItem] = [ // 基础参数
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: String(perPage)),
            URLQueryItem(name: "query", value: query) // 使用输入框关键词
        ]
        if let orientationValue = orientation.requestValue { // 方向
            queryItems.append(URLQueryItem(name: "orientation", value: orientationValue)) // 附加方向
        }
        components.queryItems = queryItems // 设置参数
        return components.url! // 返回 URL
    }

    private static func selectPhotoDownloadURL(photo: PexelsPhoto, prefer4K: Bool) -> URL { // 选择下载图
        if prefer4K { // 优先高分辨率
            return photo.src.original // 原图
        }
        return photo.src.large2x // Large2x
    }

    // MARK: - Videos

    private static func fetchVideos( // 拉取视频
        apiKey: String,
        query: String,
        page: Int,
        perPage: Int,
        orientation: PexelsOrientation,
        prefer4K: Bool
    ) async throws -> [PexelsMediaItem] {
        let url = buildVideoURL( // 构建 URL
            query: query,
            page: page,
            perPage: perPage,
            orientation: orientation
        )
        LogCenter.log("[Pexels] 视频请求URL：\(url.absoluteString)", level: .debug) // 日志
        let data = try await sendRequest(url: url, apiKey: apiKey) // 发起请求
        let decoded = try JSONDecoder().decode(PexelsVideoResponse.self, from: data) // 解析
        return decoded.videos.compactMap { video in // 映射模型
            guard let file = selectVideoFile(video: video, prefer4K: prefer4K) else { // 选择视频文件
                return nil // 没有可用文件跳过
            }
            let title = "Pexels 视频 \(video.id)" // 标题
            let previewURL = URL(string: video.image) ?? file.link // 预览图
            let previewRatio = aspectRatio(from: previewURL) // 尝试从 URL 解析预览比例
            return PexelsMediaItem( // 统一模型
                id: "video_\(video.id)", // 唯一 ID
                kind: .video, // 类型
                title: title, // 标题
                author: video.user.name, // 作者
                detailURL: URL(string: video.url) ?? file.link, // 详情链接
                previewURL: previewURL, // 预览图
                downloadURL: file.link, // 下载地址
                width: file.width ?? video.width, // 宽度
                height: file.height ?? video.height, // 高度
                duration: video.duration, // 时长
                sourceID: video.id, // 来源 ID
                previewAspectRatio: previewRatio // 预览比例
            )
        }
    }

    private static func buildVideoURL( // 构建视频接口
        query: String,
        page: Int,
        perPage: Int,
        orientation: PexelsOrientation
    ) -> URL {
        var components = URLComponents() // URL 组件
        components.scheme = "https" // 协议
        components.host = host // 主机
        components.path = "/videos/search" // 使用搜索接口
        var queryItems: [URLQueryItem] = [ // 基础参数
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "per_page", value: String(perPage)),
            URLQueryItem(name: "query", value: query) // 使用输入框关键词
        ]
        if let orientationValue = orientation.requestValue { // 方向
            queryItems.append(URLQueryItem(name: "orientation", value: orientationValue)) // 附加方向
        }
        components.queryItems = queryItems // 设置参数
        return components.url! // 返回 URL
    }

    private static func selectVideoFile(video: PexelsVideo, prefer4K: Bool) -> PexelsVideoFile? { // 选择视频源
        let mp4Files = video.videoFiles.filter { $0.fileType.contains("mp4") } // 仅 mp4
        if mp4Files.isEmpty { return nil } // 无可用文件
        if prefer4K { // 4K 优先
            let high = mp4Files
                .filter { ($0.width ?? 0) >= 3840 } // 过滤 4K+
                .sorted { ($0.width ?? 0) > ($1.width ?? 0) } // 宽度降序
                .first // 最大
            if let high { return high } // 命中 4K
        }
        return mp4Files.sorted { ($0.width ?? 0) > ($1.width ?? 0) }.first // 回退最大
    }

    // MARK: - Common

    private static func sendRequest(url: URL, apiKey: String) async throws -> Data { // 统一请求
        var request = URLRequest(url: url) // 创建请求
        request.setValue(apiKey, forHTTPHeaderField: "Authorization") // 鉴权头
        let (data, response) = try await URLSession.shared.data(for: request) // 发起请求
        try validateHTTP(response) // 校验响应
        return data // 返回数据
    }

    private static func validateHTTP(_ response: URLResponse) throws { // 校验 HTTP 响应
        guard let http = response as? HTTPURLResponse else { // 响应类型错误
            throw NSError(domain: "Pexels", code: 1, userInfo: [NSLocalizedDescriptionKey: "无效的网络响应"]) // 抛错
        }
        guard (200...299).contains(http.statusCode) else { // 状态码错误
            if http.statusCode == 401 { // Key 无效
                throw NSError(domain: "Pexels", code: 401, userInfo: [NSLocalizedDescriptionKey: "Pexels API Key 无效或未授权"]) // 抛错
            }
            throw NSError(domain: "Pexels", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "请求失败：HTTP \(http.statusCode)"]) // 抛错
        }
    }

    private static func aspectRatio(from url: URL) -> Double? { // 从 URL 解析预览宽高比
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return nil
        }
        let width = items.first(where: { $0.name == "w" })?.value.flatMap(Int.init) // 解析 w
        let height = items.first(where: { $0.name == "h" })?.value.flatMap(Int.init) // 解析 h
        guard let width, let height, height > 0 else { return nil } // 校验
        return Double(width) / Double(height) // 计算比例
    }
}

// MARK: - Decode Models

private struct PexelsPhotoResponse: Decodable { // 图片响应
    let photos: [PexelsPhoto] // 图片数组
}

private struct PexelsPhoto: Decodable { // 图片模型
    let id: Int // ID
    let width: Int // 宽
    let height: Int // 高
    let url: String // 详情链接
    let photographer: String // 摄影师
    let alt: String? // 描述
    let src: PexelsPhotoSource // 图片地址集
}

private struct PexelsPhotoSource: Decodable { // 图片地址集
    let original: URL // 原图
    let large2x: URL // 大图
    let large: URL // 预览图
}

private struct PexelsVideoResponse: Decodable { // 视频响应
    let videos: [PexelsVideo] // 视频数组
}

private struct PexelsVideo: Decodable { // 视频模型
    let id: Int // ID
    let width: Int // 宽
    let height: Int // 高
    let url: String // 详情链接
    let image: String // 预览图
    let duration: Int // 时长
    let user: PexelsVideoUser // 作者
    let videoFiles: [PexelsVideoFile] // 视频源

    enum CodingKeys: String, CodingKey { // 键映射
        case id, width, height, url, image, duration, user // 默认
        case videoFiles = "video_files" // 下划线键
    }
}

private struct PexelsVideoUser: Decodable { // 视频作者
    let name: String // 作者名
}

private struct PexelsVideoFile: Decodable { // 视频文件
    let id: Int // 文件 ID
    let width: Int? // 宽度
    let height: Int? // 高度
    let link: URL // 文件链接
    let fileType: String // 文件类型

    enum CodingKeys: String, CodingKey { // 键映射
        case id, width, height, link // 默认
        case fileType = "file_type" // 下划线键
    }
}
