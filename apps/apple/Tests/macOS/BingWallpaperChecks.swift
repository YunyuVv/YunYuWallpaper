import AppKit

/// 独立检查只输出诊断，不读写正式应用的日志和偏好。
enum LogCenter {
    /// 独立服务只需处理警告级别。
    enum Level { case warning }

    /// 复用服务的日志调用，不创建正式日志目录。
    static func log(_ message: String, level: Level) { print(message) }
}

/// 用固定响应模拟国内外出口、网络切换及失败回退。
@main
struct BingWallpaperChecks {
    static let archive = Data(#"""
    {"images":[{"startdate":"20261228","url":"https://www.bing.com/th?id=OHR.Test_1920x1080.jpg&pid=hp",
    "urlbase":"/th?id=OHR.Test","copyright":"sample","copyrightlink":"/search?q=test"}]}
    """#.utf8)

    /// 构造带状态码的 HTTP 响应，覆盖真实请求用到的状态检查。
    static func response(_ request: URLRequest, _ data: Data, status: Int = 200) -> (Data, URLResponse) {
        (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    /// 默认仅做离线检查，显式传入 --live 才请求一张真实壁纸到内存。
    static func main() async throws {
        var country = "CN\n"
        var probes = 0
        let service = BingWallpaperService { request in
            let url = request.url!
            if url.path == "/pep/gcc" {
                precondition(!request.httpShouldHandleCookies && request.timeoutInterval == 2)
                probes += 1
                return response(request, Data(country.utf8))
            }
            precondition(url.query == "format=js&idx=2&n=4&mkt=ja-JP")
            return response(request, archive)
        }
        let item = try await service.fetchWallpapers(market: "ja-JP", index: 2, count: 4)[0]
        precondition(item.url.host == "cn.bing.com" && item.market == "ja-JP")
        precondition(item.uhdImageURL?.absoluteString == "https://cn.bing.com/th?id=OHR.Test_UHD.jpg")
        precondition(item.copyrightLink?.host == item.url.host)
        precondition(item.thumbnailURLs[1].absoluteString == "https://www.bing.com/th?id=OHR.Test_1920x1080.jpg&pid=hp")
        country = "US"
        _ = try await service.fetchWallpapers(market: "ja-JP", index: 2, count: 4)
        precondition(probes == 1)
        let changed = try await service.fetchWallpapers(market: "ja-JP", index: 2, count: 4, refreshRoute: true)[0]
        precondition(probes == 2 && changed.url.host == "www.bing.com" && changed.id == item.id)
        try await checkArchiveFallback()
        try await checkMainlandFailure()
        try await checkImages(item)
        try await checkCancellation()
        print("Bing 离线检查通过")
        if CommandLine.arguments.contains("--live") {
            let live = BingWallpaperService()
            let first = try await live.fetchWallpapers(market: "zh-CN", index: 0, count: 1)[0]
            let image = await live.previewImage(for: first, preferUHD: true)
            guard let image, image.size.width > 0 else { throw URLError(.cannotDecodeContentData) }
            print("Bing 联网检查通过，列表入口 \(first.url.host ?? "")，图片尺寸 \(image.size)")
        }
    }

    /// 检测超时或返回无效数据时走国际入口，异常列表再切到国内入口。
    static func checkArchiveFallback() async throws {
        for code in [0, 403, 200] {
            var hosts: [String] = []
            let service = BingWallpaperService { request in
                let url = request.url!
                if url.path == "/pep/gcc" {
                    if code == 0 { throw URLError(.timedOut) }
                    return response(request, Data("<html>".utf8))
                }
                hosts.append(url.host!)
                if hosts.count == 1 {
                    if code == 0 { return response(request, Data(#"{"images":[]}"#.utf8)) }
                    return response(request, Data("HTML".utf8), status: code)
                }
                return response(request, archive)
            }
            let item = try await service.fetchWallpapers(market: "zh-CN", index: 0, count: 1)[0]
            precondition(hosts == ["www.bing.com", "cn.bing.com"] && item.url.host == hosts.last)
        }
    }

    /// 国内入口超时时切换国际入口，并在下一次翻页复用已成功的地址。
    static func checkMainlandFailure() async throws {
        var hosts: [String] = []
        let service = BingWallpaperService { request in
            let url = request.url!
            hosts.append(url.host!)
            if url.path == "/pep/gcc" { return response(request, Data("CN".utf8)) }
            if url.host == "cn.bing.com" { throw URLError(.timedOut) }
            return response(request, archive)
        }
        for index in 0...1 {
            let item = try await service.fetchWallpapers(market: "zh-CN", index: index, count: 1)[0]
            precondition(item.url.host == "www.bing.com" && item.market == "zh-CN")
        }
        precondition(hosts == ["gspe1-ssl.ls.apple.com", "cn.bing.com", "www.bing.com", "www.bing.com"])
    }

    /// 模拟高清图被拦截、另一入口可用，以及两个入口都只能提供普通图。
    static func checkImages(_ item: BingWallpaperItem) async throws {
        let sample = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8,
                                      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let jpg = sample.representation(using: .jpeg, properties: [:])!
        for success in [2, 3, 4] {
            var hosts: [String] = []
            let service = BingWallpaperService { request in
                hosts.append(request.url!.host!)
                precondition(request.url!.absoluteString.contains("_UHD") == (hosts.count <= 2))
                return response(request, hosts.count == success ? jpg : Data("<html>".utf8))
            }
            let result = try await service.downloadImage(for: item, preferUHD: true)
            precondition(result.data == jpg && result.usedUHD == (success == 2))
            precondition(hosts == Array(["cn.bing.com", "www.bing.com", "cn.bing.com", "www.bing.com"].prefix(success)))
        }
    }

    /// 取消地区检测时，不应继续访问任何壁纸入口。
    static func checkCancellation() async throws {
        var calls = 0
        let service = BingWallpaperService { _ in
            calls += 1
            throw URLError(.cancelled)
        }
        do {
            _ = try await service.fetchWallpapers(market: "zh-CN", index: 0, count: 1)
            preconditionFailure("取消后仍返回了数据")
        } catch is CancellationError {
            precondition(calls == 1)
        }
    }
}
