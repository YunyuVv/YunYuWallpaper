using System.Runtime.InteropServices;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.UI.Composition;
using Windows.UI.Composition.Desktop;
using WinRT;

namespace YunYu;

/// <summary>把系统播放器表面直接交给桌面合成器，避免逐帧读回 CPU。</summary>
internal sealed class VideoWallpaper : IDisposable
{
    private static Windows.System.DispatcherQueueController? controller;
    private readonly DesktopLayer layer;
    private Compositor? compositor;
    private DesktopWindowTarget? target;
    private SpriteVisual? visual;
    private CompositionSurfaceBrush? brush;
    private MediaPlayerSurface? surface;
    private MediaSource? source;
    private MediaPlayer? player;
    public Display Screen { get; }
    public bool Attached => layer.Attached;
    public bool Covered => layer.Covered;
    public bool Paused { get; private set; }
    public TimeSpan Position => player?.PlaybackSession.Position ?? TimeSpan.Zero;
    public event Action? Failed;

    /// <summary>将当前 UI 线程关联到系统合成队列，同一线程只初始化一次。</summary>
    private static void EnsureQueue()
    {
        if (Windows.System.DispatcherQueue.GetForCurrentThread() != null) return;
        Marshal.ThrowExceptionForHR(CreateDispatcherQueueController(new QueueOptions(12, 2, 2), out var raw));
        try { controller = MarshalInterface<Windows.System.DispatcherQueueController>.FromAbi(raw); }
        finally { Marshal.Release(raw); }
    }

    /// <summary>为选择的单个显示器创建静音、居中裁切的循环播放会话。</summary>
    public VideoWallpaper(Display screen, string path)
    {
        if (!File.Exists(path)) throw new FileNotFoundException("找不到视频文件。");
        Screen = screen;
        EnsureQueue();
        layer = new DesktopLayer(screen);
        try
        {
            compositor = new Compositor();
            compositor.As<ICompositorDesktopInterop>().CreateDesktopWindowTarget(layer.Handle, true, out var raw);
            try { target = MarshalInterface<DesktopWindowTarget>.FromAbi(raw); }
            finally { Marshal.Release(raw); }
            player = new MediaPlayer { IsMuted = true, IsLoopingEnabled = true, AutoPlay = false };
            player.CommandManager.IsEnabled = false;
            player.MediaFailed += OnFailure;
            surface = player.GetSurface(compositor);
            brush = compositor.CreateSurfaceBrush(surface.CompositionSurface);
            brush.Stretch = CompositionStretch.UniformToFill;
            visual = compositor.CreateSpriteVisual();
            visual.RelativeSizeAdjustment = System.Numerics.Vector2.One;
            visual.Brush = brush;
            target.Root = visual;
            source = MediaSource.CreateFromUri(new Uri(path));
            player.Source = source;
            player.Play();
            layer.Show();
        }
        catch { Dispose(); throw; }
    }

    /// <summary>把异步解码失败交给拥有该会话的窗口处理。</summary>
    private void OnFailure(MediaPlayer sender, MediaPlayerFailedEventArgs e) => Failed?.Invoke();

    /// <summary>仅在状态发生变化时启停，保持播放进度。</summary>
    public void SetPaused(bool pause)
    {
        if (Paused == pause || player == null) return;
        if (pause) player.Pause();
        else player.Play();
        Paused = pause;
    }

    /// <summary>先断开播放器和合成引用，再释放窗口，确保停止后不再持续解码。</summary>
    public void Dispose()
    {
        if (player != null)
        {
            player.MediaFailed -= OnFailure;
            player.Pause();
            player.Source = null;
        }
        if (target != null) target.Root = null;
        visual?.Dispose();
        brush?.Dispose();
        surface?.Dispose();
        player?.Dispose();
        source?.Dispose();
        target?.Dispose();
        compositor?.Dispose();
        layer.Dispose();
        player = null;
    }

    /// <summary>Windows.UI.Composition 与 Win32 子窗口之间的系统接口。</summary>
    [ComImport, Guid("29E691FA-4567-4DCA-B319-D0F207EB6807"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ICompositorDesktopInterop
    {
        // 让系统合成到指定窗口，返回的接口由调用方释放。
        void CreateDesktopWindowTarget(nint window, [MarshalAs(UnmanagedType.Bool)] bool topmost, out nint result);
    }

    /// <summary>系统队列的结构大小、线程模型及 COM 单元类型。</summary>
    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct QueueOptions(int Size, int ThreadType, int ApartmentType);

    [DllImport("CoreMessaging.dll")]
    private static extern int CreateDispatcherQueueController(QueueOptions options, out nint controller);
}
