using System.Net;
using System.Security.Cryptography;
using YunYu.Core;

namespace YunYu;

/// <summary>独立检查使用临时目录，只有显式指定 --video 才临时显示视频图层。</summary>
internal static class Program
{
    /// <summary>检查失败时以非零状态退出，方便脚本和持续集成使用。</summary>
    private static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException(name);
        Console.WriteLine("通过  " + name);
    }

    /// <summary>隔离在线联调和离线测试，不访问个人素材和偏好。</summary>
    [STAThread]
    static void Main(string[] args)
    {
        var temp = Directory.CreateTempSubdirectory("yunyu-");
        try
        {
            var lib = new Library(temp.FullName);
            if (args.Contains("--video"))
            {
                VideoChecks.Run(lib);
            }
            else if (args.Contains("--live"))
            {
                var displays = Desktop.Screens();
                Check(displays.Count > 0, "系统显示器只读枚举 " + string.Join(", ", displays.Select(d => d.Label)));
                LiveAsync(lib).GetAwaiter().GetResult();
            }
            else
            {
                DesktopChecks(temp.FullName);
                OfflineAsync(lib).GetAwaiter().GetResult();
            }
        }
        catch (Exception ex) when (args.Contains("--video"))
        {
            Console.Error.WriteLine($"{ex.GetType().Name} 0x{ex.HResult:X8} {ex.StackTrace}");
            Environment.ExitCode = 1;
        }
        finally { temp.Delete(true); }
    }

    /// <summary>模拟系统接口与屏幕热插拔，不更改实际桌面。</summary>
    private static void DesktopChecks(string folder)
    {
        var path = Path.Combine(folder, "测试图片.png");
        var primary = new Display("A", "主屏", 2880, 1800);
        var second = new Display("B", "副屏", 1920, 1080);
        var all = new Display(null, "所有显示器", 2880, 1800);
        var calls = 0;
        Func<string, string> fallback = file => { calls++; return file; };
        Action<string?, string> missing = (_, _) => throw new FileNotFoundException();
        try
        {
            Desktop.ApplyChecked(primary, path, () => [primary], (_, _) => throw new Exception("不应设置缺失文件"), fallback);
            throw new Exception("不应接受缺失文件");
        }
        catch (FileNotFoundException) { Check(calls == 0, "原图缺失时不写入桌面"); }
        File.WriteAllText(path, "mock");
        Desktop.ApplyChecked(primary, path, () => [primary], (id, file) => Check(id == primary.Id && file == path, "逐屏设置"), fallback);
        Check(calls == 0, "逐屏成功时不调用全局接口");
        Desktop.ApplyChecked(primary, path, () => [primary], missing, fallback);
        Check(calls == 1, "单屏 0x80070002 使用备用接口");
        Desktop.ApplyChecked(all, path, () => [all, primary, second], missing, fallback);
        Check(calls == 2, "明确选择全部屏幕时允许全局设置");
        var reads = 0;
        try
        {
            Desktop.ApplyChecked(primary, path, () => ++reads == 1 ? [primary] : [all, primary, second], missing, fallback);
            throw new Exception("不应覆盖其他屏幕");
        }
        catch (InvalidDataException) { Check(calls == 2 && reads == 2, "热插拔时不扩大目标屏幕范围"); }
        try
        {
            Desktop.ApplyChecked(primary, path, () => [primary], (_, _) => throw new UnauthorizedAccessException(), fallback);
            throw new Exception("不应吞掉权限错误");
        }
        catch (UnauthorizedAccessException) { Check(calls == 2, "权限错误不重试"); }
        try
        {
            Desktop.ApplyChecked(primary, path, () => [primary], missing, _ => "old.jpg");
            throw new Exception("回读不一致");
        }
        catch (InvalidDataException) { Check(true, "回读路径不匹配时不报成功"); }
    }

    /// <summary>用项目公开数据验证桌面查询、规格选择与真实文件完整性。</summary>
    private static async Task LiveAsync(Library library)
    {
        using var http = new HttpClient();
        var catalog = new Catalog(http);
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(60));
        var token = timeout.Token;
        var categories = await catalog.CategoriesAsync(token);
        Check(categories.Count > 0, "桌面分类");
        var items = await catalog.ListAsync("", null, null, token);
        var first = items.Items.First(e => e.HasImage);
        Check((await catalog.ListAsync(first.Title, null, null, token)).Items.Any(e => e.Id == first.Id), "按标题搜索");
        var detail = await catalog.DetailAsync(first.Id, token);
        Check(detail.Preview != null && detail.Renditions.Any(a => !a.IsVideo), "预览和静态成品");
        var asset = detail.Renditions.First(a => !a.IsVideo);
        var file = await catalog.DownloadAsync(first, asset, library, token);
        Check(await Library.MatchesAsync(file, asset, token), $"{first.Title} · {asset.Label} · 大小和 SHA-256");
        if (items.Items.FirstOrDefault(e => e.HasVideo) is Entry video)
        {
            var clip = await catalog.DetailAsync(video.Id, token);
            var mp4 = clip.Renditions.First(a => a.IsVideo);
            var cached = await catalog.DownloadAsync(video, mp4, library, token);
            Check(await Library.MatchesAsync(cached, mp4, token), $"{video.Title} · {mp4.Label} · 大小和 SHA-256");
            if (clip.Assets.Any(a => a.Role == "video_cover" && a.Extension != null))
                Check(library.PosterFor(library.Downloads().First(s => s.Extension == ".mp4")) != null, "MP4 本地封面");
        }
    }

    /// <summary>检查错误数据、取消、离线索引与查询参数转义。</summary>
    private static async Task OfflineAsync(Library library)
    {
        Check(PlaybackPolicy.PauseReason(true, true, true, true) == "已暂停"
            && PlaybackPolicy.PauseReason(true, false, false, false) == "已暂停", "全屏和节电解除后仍保留手动暂停");
        Check(PlaybackPolicy.PauseReason(false, true, false, false) == "预览中"
            && PlaybackPolicy.PauseReason(false, false, true, false) == "节电暂停"
            && PlaybackPolicy.PauseReason(false, false, false, true) == "全屏暂停"
            && PlaybackPolicy.PauseReason(false, false, false, false) == "", "预览、节电、全屏各自生效，条件全部解除后恢复");
        using var http = new HttpClient(new QueryHandler());
        var catalog = new Catalog(http);
        var page = await catalog.ListAsync(" a &b ", "x", "1:2", default);
        Check(page.NextCursor == "a", "分页游标");
        var bytes = "test"u8.ToArray();
        var asset = new Asset("image", 2, 2, "image/png", bytes.Length, Convert.ToHexStringLower(SHA256.HashData(bytes)), "https://example.test/?signature");
        var entry = new Entry("id", "作品", "自然", "https://example.test/thumbnail", true);
        var mp4 = asset with { Role = "video", MimeType = "video/mp4", FrameRate = 60 };
        var cover = asset with { Role = "video_cover", Url = "https://example.test/cover" };
        var video = new Details([mp4, cover, mp4 with { Role = "video_preview" }]);
        Check(video.Preview == cover.Url && video.Renditions.Single() == mp4, "封面和预览不能当作视频成品");
        Check(new Details([mp4, asset]).Renditions.SequenceEqual([asset, mp4]), "同时保留图像和视频规格");
        await library.SaveAsync(new MemoryStream(bytes), mp4, default);
        await library.SaveAsync(new MemoryStream(bytes), cover, default);
        await catalog.DownloadAsync(entry with { HasImage = false, HasVideo = true }, mp4, library, default, video);
        Check(library.Downloads().Single().Extension == ".mp4", "视频校验、复用及离线索引");
        Check(library.PosterFor(library.Downloads().Single()) == library.PathFor(cover), "离线封面按摘要复用，不存下载链接");
        File.Delete(library.PathFor(mp4));
        library.SaveFavorites([entry]);
        Check(library.Favorites().Single() == entry, "收藏存取");
        var file = library.PathFor(asset);
        await library.SaveAsync(new MemoryStream(bytes), asset, default);
        await catalog.DownloadAsync(entry, asset, library, default);
        Check(library.Downloads().Single().Title == entry.Title && !File.ReadAllText(file + ".json").Contains("signature"), "复用副本与离线索引");
        foreach (var bad in new[] { "tes"u8.ToArray(), "fail"u8.ToArray(), "tests"u8.ToArray() })
        {
            try { await library.SaveAsync(new MemoryStream(bad), asset, default); throw new Exception("错误成品未被拒绝"); }
            catch (InvalidDataException) { }
        }
        try { await library.SaveAsync(new MemoryStream(bytes), asset, new CancellationToken(true)); throw new Exception("取消失败"); }
        catch (OperationCanceledException) { }
        Check(await Library.MatchesAsync(file, asset, default) && !Directory.EnumerateFiles(library.DirectoryPath, "*.tmp").Any(),
            "截断、摘要错误、超长与取消均保留旧文件并清理临时文件");
        try { library.PathFor("../x", ".jpg"); throw new Exception("非法文件名"); }
        catch (InvalidDataException) { Check(true, "拒绝外部路径"); }
        File.Delete(file);
        Check(!library.Downloads().Any(), "跳过已移走的成品");
    }

    /// <summary>离线模拟接口，禁止访问网络并断言查询参数。</summary>
    private sealed class QueryHandler : HttpMessageHandler
    {
        /// <summary>请求与预期一致时返回带游标的空页。</summary>
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Check(request.RequestUri?.Query == "?target=desktop&limit=24&q=a%20%26b&category=x&cursor=1%3A2", "编码筛选和搜索条件");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("""{"items":[],"next_cursor":"a"}""")
            });
        }
    }
}
