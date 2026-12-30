using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.Storage.Pickers;
using Windows.System;
using System.Runtime.InteropServices;
using YunYu.Core;

namespace YunYu;

/// <summary>作品详情与本地图片共用预览、屏幕选择和应用流程。</summary>
public sealed partial class MainWindow
{
    private Card? selected;
    private Details? currentDetails;
    private CancellationTokenSource? viewerRequest;

    /// <summary>打开当前推荐作品。</summary>
    private async void OpenCover(object sender, RoutedEventArgs e) => await OpenAsync(cards[coverIndex]);

    /// <summary>打开点击的具体卡片。</summary>
    private async void OpenCard(object sender, RoutedEventArgs e) => await OpenAsync((Card)((Button)sender).Tag);

    /// <summary>仅由用户选择本机图片或视频，不进行目录扫描或上传。</summary>
    private async void PickFile(object sender, RoutedEventArgs e)
    {
        OpenLocal.IsEnabled = false;
        try
        {
            var picker = new FileOpenPicker(AppWindow.Id);
            foreach (var type in new[] { ".jpg", ".jpeg", ".png", ".mp4" }) picker.FileTypeFilter.Add(type);
            var result = await picker.PickSingleFileAsync();
            if (result != null) await OpenAsync(new Card(Path.GetFileNameWithoutExtension(result.Path), "本地图片", result.Path));
        }
        catch (Exception ex) { Message.Text = Explain(ex); }
        finally { OpenLocal.IsEnabled = true; }
    }

    /// <summary>通过系统文件管理器查看下载目录。</summary>
    private async void ShowFiles(object sender, RoutedEventArgs e)
    {
        try
        {
            Directory.CreateDirectory(library.DirectoryPath);
            if (!await Launcher.LaunchFolderPathAsync(library.DirectoryPath)) Message.Text = "无法打开下载目录。";
        }
        catch (Exception ex) { Message.Text = Explain(ex); }
    }

    /// <summary>打开作品只获取展示资源，播放、下载和应用均由用户触发。</summary>
    private async Task OpenAsync(Card card)
    {
        selected = card;
        currentDetails = null;
        Screen.IsEnabled = Resolution.IsEnabled = true;
        viewerRequest = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        var token = viewerRequest.Token;
        Gallery.Visibility = Visibility.Collapsed;
        Viewer.Visibility = Visibility.Visible;
        TitleText.Text = card.Title;
        Favorite.Visibility = Resolution.Visibility = Download.Visibility = card.Online;
        UpdateHeart(card);
        Resolution.ItemsSource = null;
        Screen.ItemsSource = null;
        Download.IsEnabled = Apply.IsEnabled = false;
        PlayClip.Visibility = Visibility.Collapsed;
        Preview.Source = null;
        Notify("");
        Busy.IsActive = true;
        try
        {
            try
            {
                var displays = Desktop.Screens();
                Screen.ItemsSource = displays;
                if (displays.Count > 0) Screen.SelectedIndex = 0;
            }
            catch (COMException) { /* 无桌面访问能力时仍可浏览和下载。 */ }
            if (card.Entry is Entry entry)
            {
                Preview.Source = card.Thumbnail;
                var detail = await catalog.DetailAsync(entry.Id, token);
                token.ThrowIfCancellationRequested();
                currentDetails = detail;
                if (detail.Preview != null) Preview.Source = new BitmapImage(new Uri(detail.Preview));
                var options = detail.Renditions;
                if (options.Length == 0) throw new InvalidDataException("当前没有可用的 JPG、PNG 或 MP4 文件。");
                Resolution.ItemsSource = options;
                Recommend();
                Download.IsEnabled = true;
            }
            else if (card.IsVideo) Preview.Source = card.LocalVideoCover;
            else
            {
                var picture = new BitmapImage();
                await using var stream = File.OpenRead(card.FilePath!);
                await picture.SetSourceAsync(stream.AsRandomAccessStream());
                token.ThrowIfCancellationRequested();
                Preview.Source = picture;
            }
            UpdateFormat();
            Apply.IsEnabled = Screen.SelectedItem != null;
            if (!Apply.IsEnabled) Notify("未识别到可用显示器。");
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception ex) { Notify(Explain(ex)); }
        finally { if (!token.IsCancellationRequested) Busy.IsActive = false; }
    }

    /// <summary>切换显示器后重新选择适合的规格，仍允许手动覆盖。</summary>
    private void SelectScreen(object sender, SelectionChangedEventArgs e)
    {
        if (Screen.SelectedItem != null && !Busy.IsActive) Recommend();
    }

    /// <summary>选择能覆盖屏幕的最小图片，没有时取最大规格。</summary>
    private void Recommend()
    {
        if (Resolution.ItemsSource is not Asset[] images || images.Length == 0) return;
        var display = Screen.SelectedItem as Display;
        var video = Resolution.SelectedItem is Asset current ? current.IsVideo : images[0].IsVideo;
        var options = images.Where(a => a.IsVideo == video).ToArray();
        Resolution.SelectedItem = options.FirstOrDefault(a => display != null &&
            a.Width >= display.Width && a.Height >= display.Height) ?? options[^1];
    }

    /// <summary>显示当前操作结果。</summary>
    private void Notify(string text)
    {
        Feedback.Text = text;
        FeedbackBox.Visibility = ShowWhen(text.Length != 0);
    }

    /// <summary>退出预览时取消未完成的请求，已发起的桌面写入不重复执行。</summary>
    private async void Back(object sender, RoutedEventArgs e)
    {
        if (selected == null) return;
        if (cinema) { SetCinema(false); return; }
        StopPreview();
        viewerRequest?.Cancel();
        viewerRequest?.Dispose();
        viewerRequest = null;
        selected = null;
        currentDetails = null;
        Viewer.Visibility = Visibility.Collapsed;
        Preview.Source = null;
        Gallery.Visibility = Visibility.Visible;
        if (tab == Likes) await RefreshAsync();
    }

    /// <summary>在列表与预览之间同步本地收藏。</summary>
    private async void ToggleLike(object sender, RoutedEventArgs e)
    {
        var card = ReferenceEquals(sender, Favorite) ? selected : ((Button)sender).Tag as Card;
        if (card?.Entry is not Entry entry) return;
        try
        {
            if (!favoritesReady) throw new InvalidDataException("无法读取本地收藏，已保留原文件。");
            var next = favorites.Where(x => x.Id != entry.Id).ToList();
            if (!card.Liked) next.Insert(0, entry);
            library.SaveFavorites(next);
            favorites = next;
            card.Mark(!card.Liked);
            UpdateHeart(card);
            if (tab == Likes && selected == null) await RefreshAsync();
        }
        catch (Exception ex)
        {
            if (selected != null) Notify(Explain(ex));
            else Message.Text = Explain(ex);
        }
    }

    /// <summary>显示预览页收藏状态。</summary>
    private void UpdateHeart(Card card)
    {
        FavoriteIcon.Glyph = card.Heart;
        FavoriteIcon.Foreground = card.Liked ? card.HeartColor : Favorite.Foreground;
        FavoriteLabel.Text = card.Liked ? "已收藏" : "收藏";
    }

    /// <summary>下载成品但不更改系统设置。</summary>
    private async void Save(object sender, RoutedEventArgs e) => await PerformAsync(MediaAction.Save);

    /// <summary>只有点击应用按钮时进入桌面写入分支。</summary>
    private async void SetDesktop(object sender, RoutedEventArgs e) => await PerformAsync(MediaAction.Apply);

    /// <summary>区分只保存、静音预览和实际设置桌面。</summary>
    private enum MediaAction { Save, Preview, Apply }

    /// <summary>捕获点击时的屏幕和规格，下载完成后检查预览是否仍有效。</summary>
    private async Task PerformAsync(MediaAction action)
    {
        if (Busy.IsActive || selected == null || viewerRequest == null) return;
        var card = selected;
        var display = Screen.SelectedItem as Display;
        bool isVideo = VideoSelected;
        if (action == MediaAction.Apply && display == null) return;
        if (action == MediaAction.Apply && isVideo && display?.Id == null)
        {
            Notify("动态壁纸请先选择一块显示器。");
            return;
        }
        var token = viewerRequest.Token;
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        timeout.CancelAfter(TimeSpan.FromMinutes(2));
        Busy.IsActive = true;
        Download.IsEnabled = Apply.IsEnabled = Screen.IsEnabled = Resolution.IsEnabled = false;
        PlayClip.IsEnabled = false;
        Notify(card.Entry == null ? "正在检查文件…" : isVideo ? "正在下载并校验视频…" : "正在下载并校验原图…");
        try
        {
            string file = card.FilePath ?? await catalog.DownloadAsync(card.Entry!,
                (Asset)Resolution.SelectedItem, library, timeout.Token, currentDetails);
            if (card.Saved is Saved saved && !await Library.MatchesAsync(file,
                new Asset("image", saved.Width, saved.Height, "", saved.Bytes, saved.Hash, ""), timeout.Token))
                throw new InvalidDataException("本地文件已更改，请重新下载。");
            timeout.Token.ThrowIfCancellationRequested();
            if (action == MediaAction.Preview)
            {
                StartPreview(file);
                Notify("");
            }
            else if (action == MediaAction.Save) Notify("已保存，可在「已下载」中查看。");
            else if (isVideo)
            {
                StopPreview();
                if (StartWallpaper(display!, file))
                    Notify($"动态壁纸已应用到{display!.Label}，关闭程序后恢复静态桌面。");
            }
            else
            {
                Desktop.Apply(display!, file);
                if (display!.Id == null || display.Id == wallpaper?.Screen.Id) EndWallpaper();
                Notify($"已应用到{display.Label}");
            }
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception ex)
        {
            if (cinema) SetCinema(false);
            Notify(Explain(ex));
        }
        finally
        {
            if (!token.IsCancellationRequested)
            {
                Busy.IsActive = false;
                Download.IsEnabled = Screen.IsEnabled = Resolution.IsEnabled = PlayClip.IsEnabled = true;
                Apply.IsEnabled = Screen.SelectedItem != null;
            }
        }
    }
}
