using Microsoft.UI.Xaml;

namespace YunYu;

/// <summary>维持应用主窗口的生命周期，关闭窗口即退出。</summary>
public partial class App : Application
{
    private MainWindow? window;

    /// <summary>加载 WinUI 主题资源。</summary>
    public App() => InitializeComponent();

    /// <summary>只打开图库，不在启动时更改系统桌面。</summary>
    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        window = new MainWindow();
        window.Activate();
    }
}
