using System.Net.Http.Json;
using System.Text.Json;

namespace YunYu.Core;

/// <summary>公开桌面作品摘要。收藏只持久化摘要，不包含限时下载地址。</summary>
public sealed record Entry(string Id, string Title, string CategoryName, string ThumbnailUrl, bool HasImage, bool HasVideo = false);

/// <summary>保留接口给出的游标，分页时不推算偏移量。</summary>
public sealed record Page<T>(T[] Items, string? NextCursor);

/// <summary>分类使用稳定的 slug 查询，用中文名展示。</summary>
public sealed record Category(string Slug, string Name);

/// <summary>当前设备可下载的一个规格，地址仅在本次请求中使用。</summary>
public sealed record Asset(string Role, int Width, int Height, string MimeType, long SizeBytes, string Sha256, string Url,
    double? FrameRate = null, long? DurationMs = null)
{
    public string? Extension => MimeType switch
    {
        "image/jpeg" => ".jpg",
        "image/png" => ".png",
        "video/mp4" when Role == "video" => ".mp4",
        _ => null
    };

    public bool IsVideo => Extension == ".mp4";
    public string Label => $"{Width} × {Height}" + (IsVideo ? $"  ·  MP4{(FrameRate > 0 ? $" {FrameRate:0.#} fps" : "")}" : "")
        + $"  ·  {SizeBytes / 1048576.0:0.##} MB";
}

/// <summary>成品与展示资源分离，视频封面不作为可应用的静态成品。</summary>
public sealed record Details(Asset[] Assets)
{
    public Asset[] Renditions => Assets.Where(a => (a.Role == "image" && a.Extension != null) || a.IsVideo)
        .OrderBy(a => a.IsVideo).ThenBy(a => (long)a.Width * a.Height).ToArray();
    public string? Preview => Assets.FirstOrDefault(a => a.Role == "preview")?.Url
        ?? Assets.FirstOrDefault(a => a.Role == "video_cover")?.Url;
}

/// <summary>云屿公开图库客户端。禁止将作品地址、签名或请求参数写入日志。</summary>
public sealed class Catalog(HttpClient http)
{
    public const string Origin = "https://yunyuwallpaper.ideaflow.top/api/v1/";
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };

    /// <summary>首页及搜索共用相同参数，翻页时只增加游标。</summary>
    public Task<Page<Entry>> ListAsync(string search, string? category, string? cursor, CancellationToken token)
    {
        var query = "wallpapers?target=desktop&limit=24";
        if (!string.IsNullOrWhiteSpace(search)) query += "&q=" + Uri.EscapeDataString(search.Trim());
        if (!string.IsNullOrEmpty(category)) query += "&category=" + Uri.EscapeDataString(category);
        if (!string.IsNullOrEmpty(cursor)) query += "&cursor=" + Uri.EscapeDataString(cursor);
        return ReadAsync<Page<Entry>>(query, token);
    }

    /// <summary>读取筛选栏可用分类，避免把服务端分类写死在界面中。</summary>
    public async Task<List<Category>> CategoriesAsync(CancellationToken token)
    {
        List<Category> categories = [];
        string? cursor = null;
        do
        {
            var query = "categories?target=desktop&limit=50";
            if (cursor != null) query += "&cursor=" + Uri.EscapeDataString(cursor);
            var page = await ReadAsync<Page<Category>>(query, token);
            categories.AddRange(page.Items);
            cursor = page.NextCursor;
        } while (cursor != null);
        return categories;
    }

    /// <summary>每次打开作品或重新下载时取得有效规格。</summary>
    public Task<Details> DetailAsync(string id, CancellationToken token) =>
        ReadAsync<Details>("wallpapers/" + Uri.EscapeDataString(id) + "?target=desktop", token);

    /// <summary>处理接口的下划线字段格式和空响应。</summary>
    private async Task<T> ReadAsync<T>(string path, CancellationToken token) =>
        await http.GetFromJsonAsync<T>(Origin + path, Json, token) ?? throw new InvalidDataException("图库返回了空数据。");

    /// <summary>先检查本地副本。下载前确认原规格仍然存在，避免覆盖用户已选作品。</summary>
    public async Task<string> DownloadAsync(Entry entry, Asset chosen, Library library, CancellationToken token, Details? details = null)
    {
        var file = library.PathFor(chosen);
        if (!await Library.MatchesAsync(file, chosen, token))
        {
            details = await DetailAsync(entry.Id, token);
            var current = details.Renditions.FirstOrDefault(a =>
                a.Sha256 == chosen.Sha256 && a.SizeBytes == chosen.SizeBytes && a.Extension == chosen.Extension)
                ?? throw new InvalidDataException("作品已更新，请重新打开预览。");
            await FetchAsync(current, library, token);
        }
        var poster = chosen.IsVideo ? details?.Assets.FirstOrDefault(a =>
            a.Role == "video_cover" && a.Extension is ".jpg" or ".png") : null;
        if (poster != null)
        {
            try
            {
                using var budget = CancellationTokenSource.CreateLinkedTokenSource(token);
                budget.CancelAfter(TimeSpan.FromSeconds(4));
                if (!await Library.MatchesAsync(library.PathFor(poster), poster, budget.Token))
                    await FetchAsync(poster, library, budget.Token);
            }
            catch (Exception) when (!token.IsCancellationRequested)
            {
                // 封面是可选资源，失败不影响已完成校验的 MP4。
                poster = null;
            }
        }
        token.ThrowIfCancellationRequested();
        library.Remember(entry, chosen, poster);
        return file;
    }

    /// <summary>以同一套下载和校验规则保存作品及静态封面。</summary>
    private async Task FetchAsync(Asset asset, Library library, CancellationToken token)
    {
        if (!Uri.TryCreate(asset.Url, UriKind.Absolute, out var uri) || uri.Scheme != "https")
            throw new InvalidDataException("下载地址无效。");
        using var response = await http.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead, token);
        response.EnsureSuccessStatusCode();
        await using var input = await response.Content.ReadAsStreamAsync(token);
        await library.SaveAsync(input, asset, token);
    }
}
