using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.System;
using Windows.System.Power;
using YunYu.Core;

namespace YunYu;

/// <summary>同一时间最多解码一路视频。预览期间暂停桌面，退出预览后恢复原暂停策略。</summary>
public sealed partial class MainWindow
{
    private VideoWallpaper? wallpaper;
    private MediaPlayer? clip;
    private MediaSource? clipSource;
    private bool manualPause;
    private bool cinema;
    private readonly DispatcherTimer desktopTimer = new() { Interval = TimeSpan.FromSeconds(2) };
    private readonly DispatcherTimer fadeTimer = new() { Interval = TimeSpan.FromSeconds(2) };
    private bool VideoSelected => selected?.Entry != null ? Resolution.SelectedItem is Asset { IsVideo: true } : selected?.IsVideo == true;

    /// <summary>绑定窗口失活、沉浸预览和桌面节能事件。未设置视频时不运行桌面计时器。</summary>
    private void InitializePlayback()
    {
        desktopTimer.Tick += (_, _) => CheckDesktop();
        fadeTimer.Tick += (_, _) =>
        {
            fadeTimer.Stop();
            if (cinema) Cinema.Opacity = 0;
            if (clip != null) PlayClip.Opacity = 0;
        };
        Viewer.PointerMoved += (_, _) => RevealControls();
        Viewer.Tapped += (_, _) => RevealControls();
        Root.AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(OnPreviewKey), true);
        Activated += (_, args) =>
        {
            if (args.WindowActivationState == WindowActivationState.Deactivated && clip != null)
                StopPreview();
        };
    }

    /// <summary>沉浸模式下按 Esc 先退出全屏。</summary>
    private void OnPreviewKey(object sender, KeyRoutedEventArgs args)
    {
        if (args.Key != VirtualKey.Escape || !cinema) return;
        args.Handled = true;
        SetCinema(false);
    }

    /// <summary>鼠标移动时重新显示操作按钮。</summary>
    private void RevealControls()
    {
        Cinema.Opacity = PlayClip.Opacity = 1;
        fadeTimer.Stop();
        if (cinema || clip != null) fadeTimer.Start();
    }

    /// <summary>切换无边框原比例大图或视频预览。</summary>
    private void ToggleCinema(object sender, RoutedEventArgs e) => SetCinema(!cinema);

    /// <summary>全屏隐藏标题、选择器和下载栏，退出后恢复原窗口。</summary>
    private void SetCinema(bool active)
    {
        cinema = active;
        AppWindow.SetPresenter(active ? AppWindowPresenterKind.FullScreen : AppWindowPresenterKind.Default);
        ViewerTools.Visibility = Top.Visibility = ShowWhen(!active);
        CinemaIcon.Glyph = active ? "\uE73F" : "\uE740";
        RevealControls();
        Cinema.Focus(FocusState.Programmatic);
    }

    /// <summary>用户切换视频和图片规格时移除旧预览。</summary>
    private void ChooseFormat(object sender, SelectionChangedEventArgs args)
    {
        StopPreview();
        if (Resolution.SelectedItem is Asset) UpdateFormat();
    }

    /// <summary>动态壁纸只绑定一块屏幕，静态图片保留全屏选择能力。</summary>
    private void UpdateFormat()
    {
        bool video = VideoSelected;
        if (video && Screen.SelectedItem is Display { Id: null } && Screen.Items.Count > 1)
            Screen.SelectedIndex = 1;
        Download.Content = video ? "下载视频" : "下载原图";
        Apply.Content = video ? "设为动态壁纸" : "设为壁纸";
        PlayClip.Visibility = ShowWhen(video);
        PlayClip.IsEnabled = true;
        PlayLabel.Text = selected?.Entry == null ? "播放预览" : "下载并预览";
        RevealControls();
    }

    /// <summary>点击预览时才下载和解码，停止后回到封面。</summary>
    private async void TogglePreview(object sender, RoutedEventArgs args)
    {
        if (clip == null) await PerformAsync(MediaAction.Preview);
        else StopPreview();
    }

    /// <summary>从已校验文件创建循环预览，播放控件不注册系统媒体快捷键。</summary>
    private void StartPreview(string path)
    {
        StopPreview();
        try
        {
            clip = new MediaPlayer { IsMuted = true, IsLoopingEnabled = true, AutoPlay = false };
            clip.CommandManager.IsEnabled = false;
            var active = clip;
            clip.MediaFailed += (_, _) => DispatcherQueue.TryEnqueue(() =>
            {
                if (!ReferenceEquals(clip, active)) return;
                StopPreview();
                if (cinema) SetCinema(false);
                Notify("视频无法播放，请检查格式和系统解码器。");
            });
            CheckDesktop();
            clipSource = MediaSource.CreateFromUri(new Uri(path));
            clip.Source = clipSource;
            PlayerView.SetMediaPlayer(clip);
            PlayerView.Visibility = Visibility.Visible;
            clip.Play();
            PlayIcon.Glyph = "\uE71A";
            PlayLabel.Text = "停止预览";
            RevealControls();
        }
        catch { StopPreview(); throw; }
    }

    /// <summary>解除预览表面与媒体源的绑定，关闭后不再解码。</summary>
    private void StopPreview()
    {
        fadeTimer.Stop();
        if (clip == null) return;
        PlayerView.Visibility = Visibility.Collapsed;
        PlayerView.SetMediaPlayer(null);
        clip.Pause();
        clip.Source = null;
        clip.Dispose();
        clipSource?.Dispose();
        clipSource = null;
        clip = null;
        PlayIcon.Glyph = "\uE768";
        PlayLabel.Text = "播放预览";
        RevealControls();
        CheckDesktop();
    }

    /// <summary>新图层成功创建后才释放旧图层；异步错误只影响当前会话。</summary>
    private bool StartWallpaper(Display screen, string path)
    {
        var active = new VideoWallpaper(screen, path);
        EndWallpaper();
        wallpaper = active;
        active.Failed += () => DispatcherQueue.TryEnqueue(() =>
        {
            if (wallpaper == active) ReportPlaybackFailure("视频播放失败，请检查系统解码器。");
        });
        Playback.Visibility = Visibility.Visible;
        desktopTimer.Start();
        CheckDesktop();
        return wallpaper == active;
    }

    /// <summary>单独记录手动暂停，解除全屏或节电时不会擅自恢复。</summary>
    private void PauseVideo(object sender, RoutedEventArgs e)
    {
        manualPause = !manualPause;
        CheckDesktop();
    }

    /// <summary>屏幕、节电和预览条件叠加，变化时才真正启停播放器。</summary>
    private void CheckDesktop()
    {
        if (wallpaper == null) return;
        try
        {
            if (!wallpaper.Attached || !Desktop.Screens().Contains(wallpaper.Screen))
            {
                ReportPlaybackFailure("桌面或显示器已变更，请重新应用动态壁纸。");
                return;
            }
            var reason = PlaybackPolicy.PauseReason(manualPause, clip != null,
                PowerManager.EnergySaverStatus == EnergySaverStatus.On, wallpaper.Covered);
            wallpaper.SetPaused(reason != "");
            PlaybackLabel.Text = reason == "" ? "动态壁纸播放中" : reason;
            PauseWallpaper.Content = manualPause ? "继续" : "暂停";
        }
        catch (Exception) { ReportPlaybackFailure("无法继续播放，请重新选择视频。"); }
    }

    /// <summary>撤下失效的播放层，保留原有静态桌面。</summary>
    private void ReportPlaybackFailure(string text)
    {
        EndWallpaper();
        if (selected != null) Notify(text);
        else Message.Text = text;
    }

    /// <summary>从常驻标题栏停止当前动态壁纸。</summary>
    private void StopVideo(object sender, RoutedEventArgs e)
    {
        EndWallpaper();
        if (selected != null) Notify("已停止动态壁纸。");
    }

    /// <summary>关闭程序、停止视频或成功切换为静态图片时释放全部桌面播放资源。</summary>
    private void EndWallpaper()
    {
        desktopTimer.Stop();
        wallpaper?.Dispose();
        wallpaper = null;
        manualPause = false;
        Playback.Visibility = Visibility.Collapsed;
    }
}
