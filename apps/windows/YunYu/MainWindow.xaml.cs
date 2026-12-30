using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using System.Collections.ObjectModel;
using System.Runtime.InteropServices;
using YunYu.Core;

namespace YunYu;

/// <summary>图库界面只管理页面状态。网络、文件和桌面写入分别由独立服务处理。</summary>
public sealed partial class MainWindow : Window
{
    private readonly HttpClient http = new() { Timeout = TimeSpan.FromSeconds(35) };
    private readonly Catalog catalog;
    private readonly Library library = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "YunYuWallpaper"));
    private readonly ObservableCollection<Card> cards = [];
    private readonly CancellationTokenSource lifetime = new();
    private CancellationTokenSource? listRequest;
    private CancellationTokenSource? coverRequest;
    private List<Entry> favorites = [];
    private Button tab = null!;
    private string query = "";
    private string? category;
    private string? cursor;
    private int coverIndex;
    private bool changing;
    private bool favoritesReady;

    /// <summary>根据当前桌面缩放换算起始窗口尺寸。</summary>
    [DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(IntPtr window);

    /// <summary>使用可拖动的原生标题栏，启动时限制在桌面工作区内。</summary>
    public MainWindow()
    {
        InitializeComponent();
        catalog = new Catalog(http);
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "YunYu.ico"));
        AppWindow.TitleBar.ButtonBackgroundColor = Microsoft.UI.Colors.Transparent;
        AppWindow.TitleBar.ButtonForegroundColor = Microsoft.UI.Colors.White;
        AppWindow.TitleBar.ButtonInactiveBackgroundColor = Microsoft.UI.Colors.Transparent;
        AppWindow.TitleBar.ButtonInactiveForegroundColor = Microsoft.UI.Colors.LightGray;
        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        int w = Math.Min(area.Width, (int)(1120 * scale)), h = Math.Min(area.Height, (int)(810 * scale));
        AppWindow.MoveAndResize(new(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = Math.Min(area.Width, (int)(768 * scale));
            presenter.PreferredMinimumHeight = Math.Min(area.Height, (int)(500 * scale));
        }
        Cards.ItemsSource = cards;
        InitializePlayback();
        Closed += (_, _) =>
        {
            lifetime.Cancel();
            StopPreview();
            EndWallpaper();
            http.Dispose();
        };
    }

    /// <summary>先显示主界面再取数据，损坏的收藏文件不做自动覆盖。</summary>
    private async void OnLoaded(object sender, RoutedEventArgs e)
    {
        try { favorites = library.Favorites(); favoritesReady = true; }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Text.Json.JsonException)
        { favoritesReady = false; }
        tab = Explore;
        await RefreshAsync();
    }

    /// <summary>按可用宽度分列，保持缩略图接近 16:9。</summary>
    private void ResizeGrid(object sender, SizeChangedEventArgs e)
    {
        double width = e.NewSize.Width;
        if (width < 1 || width == e.PreviousSize.Width) return;
        int columns = Math.Clamp((int)((width + 16) / 310), 1, 6);
        TileLayout.MaximumRowsOrColumns = columns;
        TileLayout.MinItemWidth = Math.Floor(width / columns - 18);
        TileLayout.MinItemHeight = Math.Round(((width + 16) / columns - 16) * 9 / 16);
        Hero.Height = Math.Clamp(width * .425, 345, 620);
        Search.Width = Math.Clamp(width - 490, 120, 254);
    }

    /// <summary>切换主页标签时只清除搜索，不改变收藏和原图。</summary>
    private async void Navigate(object sender, RoutedEventArgs e)
    {
        if (ReferenceEquals(sender, tab)) return;
        tab = (Button)sender;
        query = Search.Text = "";
        await RefreshAsync();
    }

    /// <summary>按回车或点击放大镜后提交，避免中文输入法组词时逐字请求。</summary>
    private async void Submit(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        if (args.QueryText.Trim().Length > 80)
        {
            sender.Text = args.QueryText.Trim()[..80];
            sender.PlaceholderText = "最多输入 80 个字符";
            return;
        }
        query = args.QueryText.Trim();
        await RefreshAsync();
    }

    /// <summary>清空搜索框后恢复当前栏目。</summary>
    private async void SearchChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (sender.Text.Length == 0 && query.Length != 0)
        {
            query = "";
            await RefreshAsync();
        }
    }

    /// <summary>忽略初始化选项时产生的事件，切换分类总是从第一页开始。</summary>
    private async void FilterChanged(object sender, SelectionChangedEventArgs args)
    {
        if (changing || Filter.SelectedItem is not Category item || tab != Explore) return;
        category = string.IsNullOrEmpty(item.Slug) ? null : item.Slug;
        await RefreshAsync();
    }

    /// <summary>重新请求本栏内容，用于断网重试和检查本地文件变化。</summary>
    private async void Reload(object sender, RoutedEventArgs e) => await RefreshAsync();

    /// <summary>保留筛选条件继续加载。</summary>
    private async void LoadMore(object sender, RoutedEventArgs e) => await RefreshAsync(true);

    /// <summary>为列表实现单个在途请求，旧页响应不得写进新页面。</summary>
    private async Task RefreshAsync(bool append = false)
    {
        listRequest?.Cancel();
        listRequest?.Dispose();
        listRequest = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        var token = listRequest.Token;
        try
        {
            if (!append)
            {
                cursor = null;
                ShowCover(false);
                cards.Clear();
                Scroll.ChangeView(null, 0, null, true);
                foreach (var button in new[] { Explore, Likes, Files })
                {
                    button.Background = new SolidColorBrush(button == tab
                        ? Windows.UI.Color.FromArgb(58, 214, 233, 255) : Microsoft.UI.Colors.Transparent);
                    button.Foreground = (Brush)Root.Resources[button == tab ? "Blue" : "Muted"];
                }
                Filter.Visibility = ShowWhen(tab == Explore);
                OpenFolder.Visibility = ShowWhen(tab == Files);
                Heading.Text = query != "" ? "搜索结果" : tab == Explore ? "最新壁纸" : tab == Likes ? "我的收藏" : "已下载";
            }
            Message.Text = "";
            More.Visibility = Visibility.Collapsed;
            Loading.IsActive = tab == Explore;
            Loading.Visibility = ShowWhen(Loading.IsActive);
            if (tab == Explore)
            {
                if (Filter.ItemsSource == null) _ = LoadFiltersAsync(token);
                var page = await catalog.ListAsync(query, category, cursor, token);
                token.ThrowIfCancellationRequested();
                foreach (var entry in page.Items.Where(x => x.HasImage || x.HasVideo)) cards.Add(OnlineCard(entry));
                cursor = page.NextCursor;
                if (cards.Count > 0 && query == "" && category == null && Hero.Visibility != Visibility.Visible)
                    ShowCover(true);
            }
            else if (tab == Likes)
            {
                foreach (var entry in favorites.Where(item => Matches(item.Title) || Matches(item.CategoryName)))
                    cards.Add(OnlineCard(entry));
            }
            else
            {
                foreach (var saved in library.Downloads().Where(item => Matches(item.Title)))
                    cards.Add(new Card(saved.Title, $"{saved.Width} × {saved.Height}",
                        library.PathFor(saved.Hash, saved.Extension), saved: saved, poster: library.PosterFor(saved)));
            }
            if (cards.Count == 0)
                Message.Text = query != "" ? "没有找到匹配的壁纸" : tab == Likes ? "还没有收藏，点击壁纸上的爱心即可收藏"
                    : tab == Files ? "下载的壁纸会显示在这里" : "暂无壁纸";
            if (tab == Likes && !favoritesReady) Message.Text = "无法读取本地收藏，请检查收藏文件。";
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception ex) { Message.Text = Explain(ex); }
        finally
        {
            if (!token.IsCancellationRequested)
            {
                Loading.IsActive = false;
                Loading.Visibility = Visibility.Collapsed;
                More.Visibility = ShowWhen(cursor != null);
            }
        }
    }

    /// <summary>分类请求独立失败时仍能浏览作品。</summary>
    private async Task LoadFiltersAsync(CancellationToken token)
    {
        try
        {
            var options = await catalog.CategoriesAsync(token);
            token.ThrowIfCancellationRequested();
            options.Insert(0, new Category("", "全部分类"));
            changing = true;
            Filter.ItemsSource = options;
            Filter.SelectedIndex = 0;
        }
        catch (Exception) when (token.IsCancellationRequested) { }
        catch (Exception) { Filter.PlaceholderText = "分类加载失败"; }
        finally { changing = false; }
    }

    /// <summary>收藏和已下载在当前设备搜索。</summary>
    private bool Matches(string text) => text.Contains(query, StringComparison.OrdinalIgnoreCase);

    /// <summary>把收藏状态投影到作品卡片。</summary>
    private Card OnlineCard(Entry entry)
    {
        var card = new Card(entry.Title, entry.CategoryName, entry.ThumbnailUrl, entry);
        card.Mark(favorites.Any(item => item.Id == entry.Id));
        return card;
    }

    /// <summary>取消旧封面请求，按需加载大图。</summary>
    private void ShowCover(bool show, int index = 0)
    {
        coverRequest?.Cancel();
        coverRequest?.Dispose();
        coverRequest = null;
        Hero.Visibility = ShowWhen(show);
        Body.Margin = new Thickness(28, show ? 4 : 116, 28, 32);
        if (!show) { Cover.Source = null; return; }
        coverIndex = (index + cards.Count) % cards.Count;
        Arrows.Visibility = ShowWhen(cards.Count > 1);
        var card = cards[coverIndex];
        HeroTitle.Text = card.Title;
        HeroKind.Text = card.IsVideo ? "动态壁纸   /   " + card.Subtitle : "云屿推荐   /   " + card.Subtitle;
        HeroGlyph.Glyph = card.IsVideo ? "\uE768" : "\uE735";
        Slide.Text = $"{coverIndex + 1:00}  /  {cards.Count:00}";
        Cover.Source = card.Thumbnail;
        coverRequest = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
        _ = ImproveCoverAsync(card.Entry!, coverRequest.Token);
    }

    /// <summary>推荐图先显示缩略图，预览失败时保留原内容。</summary>
    private async Task ImproveCoverAsync(Entry entry, CancellationToken token)
    {
        try
        {
            var detail = await catalog.DetailAsync(entry.Id, token);
            if (detail.Preview is string url && !token.IsCancellationRequested)
            {
                var bytes = await http.GetByteArrayAsync(url, token);
                using var stream = new MemoryStream(bytes);
                var bitmap = new BitmapImage();
                await bitmap.SetSourceAsync(stream.AsRandomAccessStream());
                if (!token.IsCancellationRequested) Cover.Source = bitmap;
            }
        }
        catch (Exception) { /* 推荐图是可选增强，列表仍可用。 */ }
    }

    /// <summary>切换至上一件推荐作品。</summary>
    private void Previous(object sender, RoutedEventArgs e) => ShowCover(true, coverIndex - 1);

    /// <summary>切换至下一件推荐作品。</summary>
    private void Next(object sender, RoutedEventArgs e) => ShowCover(true, coverIndex + 1);

    /// <summary>把可见条件用于多个原生控件。</summary>
    private static Visibility ShowWhen(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>错误只展示可操作的信息，不泄漏任何带签名的 URL。</summary>
    private static string Explain(Exception ex) => ex switch
    {
        HttpRequestException { StatusCode: System.Net.HttpStatusCode.NotFound } => "作品已下架或暂不可用。",
        HttpRequestException or OperationCanceledException => "网络连接失败，请检查网络后重试。",
        UnauthorizedAccessException => "无法访问文件，请检查读写权限。",
        InvalidDataException or FileNotFoundException => ex.Message,
        System.ComponentModel.Win32Exception error => $"Windows 设置壁纸失败（错误码 {error.NativeErrorCode}）。",
        IOException => "无法读写图片，请检查文件和磁盘空间。",
        COMException => "系统操作未完成，请检查显示器和文件状态。",
        _ => "操作未完成，请刷新后重试。"
    };
}
