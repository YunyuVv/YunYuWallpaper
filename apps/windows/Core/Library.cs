using System.Security.Cryptography;
using System.Text.Json;

namespace YunYu.Core;

/// <summary>离线文件索引只保留摘要、大小和展示信息，不保存网络链接。</summary>
public sealed record Saved(string Title, string Hash, string Extension, long Bytes, int Width, int Height,
    string? PosterHash = null, string? PosterExtension = null);

/// <summary>将应用管理的原图、收藏与用户主动打开的本地文件分开。</summary>
public sealed class Library(string root)
{
    private string FavoritesPath => Path.Combine(root, "favorites.json");
    public string DirectoryPath => Path.Combine(root, "Images");

    /// <summary>从本地读取收藏摘要，断网时仍能显示标题并取消收藏。</summary>
    public List<Entry> Favorites() => File.Exists(FavoritesPath)
        ? JsonSerializer.Deserialize<List<Entry>>(File.ReadAllBytes(FavoritesPath)) ?? [] : [];

    /// <summary>先写磁盘再更新界面，避免收藏状态与文件不一致。</summary>
    public void SaveFavorites(List<Entry> items) => Store(FavoritesPath, items);

    /// <summary>使用摘要作为文件名，避免作品标题中的特殊字符或路径分隔符。</summary>
    public string PathFor(Asset asset) => PathFor(asset.Sha256, asset.Extension);

    /// <summary>离线索引中的路径也必须位于本机图库目录。</summary>
    public string PathFor(string hash, string? extension)
    {
        if (hash is not { Length: 64 } || !hash.All(Uri.IsHexDigit) || extension is not (".jpg" or ".png" or ".mp4"))
            throw new InvalidDataException("无法识别文件格式或摘要。");
        return Path.Combine(DirectoryPath, hash + extension);
    }

    /// <summary>已下载页面按保存时间倒序展示，忽略已移走的文件和损坏的索引。</summary>
    public IEnumerable<Saved> Downloads()
    {
        if (!Directory.Exists(DirectoryPath)) yield break;
        foreach (var path in Directory.EnumerateFiles(DirectoryPath, "*.json").OrderByDescending(File.GetLastWriteTimeUtc))
        {
            Saved? item;
            try
            {
                item = JsonSerializer.Deserialize<Saved>(File.ReadAllBytes(path));
                if (item == null || !File.Exists(PathFor(item.Hash, item.Extension))) continue;
            }
            catch (Exception ex) when (ex is JsonException or IOException or InvalidDataException) { continue; }
            yield return item;
        }
    }

    /// <summary>仅在校验完成后登记本地成品。</summary>
    public void Remember(Entry entry, Asset asset, Asset? poster = null) =>
        Store(PathFor(asset) + ".json", new Saved(entry.Title, asset.Sha256, asset.Extension!,
            asset.SizeBytes, asset.Width, asset.Height, poster?.Sha256, poster?.Extension));

    /// <summary>只按本地摘要查找静态封面，旧索引和已移走的封面继续使用系统缩略图。</summary>
    public string? PosterFor(Saved saved)
    {
        if (saved.PosterHash == null || saved.PosterExtension is not (".jpg" or ".png")) return null;
        try
        {
            string path = PathFor(saved.PosterHash, saved.PosterExtension);
            return File.Exists(path) ? path : null;
        }
        catch (InvalidDataException) { return null; }
    }

    /// <summary>临时文件与目标同目录，避免程序中断时截断旧数据。</summary>
    private static void Store<T>(string path, T value)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + "." + Guid.NewGuid() + ".tmp";
        try
        {
            File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(value));
            File.Move(temp, path, true);
        }
        finally { File.Delete(temp); }
    }

    /// <summary>缓存命中也要核对字节数和 SHA-256，文件名本身不足以证明内容完整。</summary>
    public static async Task<bool> MatchesAsync(string file, Asset asset, CancellationToken token)
    {
        if (!File.Exists(file) || new FileInfo(file).Length != asset.SizeBytes) return false;
        await using var stream = File.OpenRead(file);
        var digest = await SHA256.HashDataAsync(stream, token);
        return Convert.ToHexStringLower(digest).Equals(asset.Sha256, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>按声明的长度流式写入，校验成功后才替换同一摘要下的损坏副本。</summary>
    public async Task SaveAsync(Stream input, Asset asset, CancellationToken token)
    {
        var file = PathFor(asset);
        Directory.CreateDirectory(DirectoryPath);
        var temp = file + "." + Guid.NewGuid() + ".tmp";
        try
        {
            await using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920, true))
            {
                var buffer = new byte[81920];
                int read;
                while ((read = await input.ReadAsync(buffer, token)) > 0)
                {
                    if (output.Position + read > asset.SizeBytes) throw new InvalidDataException("文件大小异常。");
                    await output.WriteAsync(buffer.AsMemory(0, read), token);
                }
            }
            if (!await MatchesAsync(temp, asset, token))
                throw new InvalidDataException("文件校验失败，请重新下载。");
            token.ThrowIfCancellationRequested();
            File.Move(temp, file, true);
        }
        finally { File.Delete(temp); }
    }
}
