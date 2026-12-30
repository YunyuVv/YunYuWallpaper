using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using System.ComponentModel;
using YunYu.Core;

namespace YunYu;

/// <summary>线上作品和本地图片共用预览入口，只有线上作品可收藏。</summary>
public sealed class Card(string title, string subtitle, string thumbnail, Entry? entry = null, Saved? saved = null,
    string? poster = null)
    : INotifyPropertyChanged
{
    public string Title => title;
    public string Subtitle => subtitle;
    public Entry? Entry => entry;
    public Saved? Saved => saved;
    public string? FilePath => entry == null ? thumbnail : null;
    public bool IsVideo => entry?.HasVideo == true ||
        string.Equals(Path.GetExtension(FilePath), ".mp4", StringComparison.OrdinalIgnoreCase);
    public Visibility VideoBadge => IsVideo ? Visibility.Visible : Visibility.Collapsed;
    public Visibility Online => entry != null ? Visibility.Visible : Visibility.Collapsed;
    public bool Liked { get; private set; }
    public string Heart => Liked ? "\uEB52" : "\uEB51";
    public SolidColorBrush HeartColor => new(Liked ? Windows.UI.Color.FromArgb(255, 255, 117, 136) : Microsoft.UI.Colors.White);
    public BitmapImage Thumbnail => FilePath != null && IsVideo && poster == null ? LocalPoster(FilePath)
        : new() { DecodePixelWidth = 640, UriSource = new Uri(poster ?? thumbnail) };
    public BitmapImage LocalVideoCover => poster == null ? Thumbnail : new BitmapImage(new Uri(poster));

    /// <summary>用文件系统的视频缩略图显示本地作品，不在卡片中创建播放器。</summary>
    private static BitmapImage LocalPoster(string path)
    {
        var picture = new BitmapImage();
        _ = LoadPosterAsync(path, picture);
        return picture;
    }

    /// <summary>系统无缩略图时保留卡片上的播放标志和标题。</summary>
    private static async Task LoadPosterAsync(string path, BitmapImage picture)
    {
        try
        {
            var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
            using var poster = await file.GetThumbnailAsync(Windows.Storage.FileProperties.ThumbnailMode.SingleItem, 640);
            if (poster != null) await picture.SetSourceAsync(poster);
        }
        catch (Exception) { /* 缩略图失败不影响读取原文件。 */ }
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    /// <summary>只更新收藏图标，保留滚动位置和已加载的图片。</summary>
    public void Mark(bool liked)
    {
        Liked = liked;
        PropertyChanged?.Invoke(this, new(nameof(Heart)));
        PropertyChanged?.Invoke(this, new(nameof(HeartColor)));
    }
}
