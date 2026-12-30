using System.ComponentModel;
using System.Runtime.InteropServices;

namespace YunYu;

/// <summary>仅创建本进程的无输入子窗口。系统桌面的图标和静态壁纸窗口由 Explorer 保持所有权。</summary>
internal sealed class DesktopLayer : IDisposable
{
    public nint Handle { get; private set; }
    private readonly nint parent;
    private readonly nint icons;
    private readonly Display screen;

    /// <summary>定位经典或分层桌面。识别失败时不创建普通置顶窗口。</summary>
    public DesktopLayer(Display display)
    {
        screen = Desktop.Screens().SingleOrDefault(d => d.Id == display.Id && d.Id != null)
            ?? throw new InvalidDataException("请选择一块已连接的显示器。");
        var desktop = FindWindowEx(0, 0, "Progman", null);
        if (desktop == 0) throw new InvalidDataException("未找到 Windows 桌面。");
        // 请求 Explorer 分离图标层与壁纸层。旧系统的 WorkerW 在顶层，新系统在 Progman 下。
        SendMessageTimeout(desktop, 0x052C, 0xD, 1, 2, 1000, out _);
        nint view = FindWindowEx(desktop, 0, "SHELLDLL_DefView", null);
        var layered = view != 0 && FindWindowEx(desktop, 0, "WorkerW", null) != 0;
        nint host = layered ? desktop : 0;
        if (!layered)
        {
            EnumWindows((window, _) =>
            {
                var child = FindWindowEx(window, 0, "SHELLDLL_DefView", null);
                if (child == 0) return true;
                view = child;
                host = FindWindowEx(0, window, "WorkerW", null);
                return false;
            }, 0);
        }
        if (host == 0 || view == 0) throw new InvalidDataException("此桌面不支持图标下方的视频图层。");
        parent = host;
        icons = view;
        var point = new Point { X = screen.Left, Y = screen.Top };
        if (!ScreenToClient(parent, ref point)) throw new Win32Exception();
        const int childStyle = 0x40000000 | 0x04000000 | 0x02000000;
        const int noInput = 0x08000000 | 0x20;
        Handle = CreateWindowEx(noInput | (layered ? 0x80000 : 0), "Static", "YunYuVideo", childStyle,
            point.X, point.Y, screen.Width, screen.Height, parent, 0, 0, 0);
        if (Handle == 0) throw new Win32Exception();
        if (layered && !SetLayeredWindowAttributes(Handle, 0, 255, 2))
        {
            Dispose();
            throw new InvalidDataException("桌面不支持分层子窗口。");
        }
        if (!SetWindowPos(Handle, layered ? icons : 0, point.X, point.Y, screen.Width, screen.Height, 0x0010))
        {
            var error = new Win32Exception();
            Dispose();
            throw error;
        }
    }

    /// <summary>媒体开始播放后再显示，不激活桌面窗口。</summary>
    public void Show() => ShowWindow(Handle, 4);

    /// <summary>桌面重建或切换会话后不再驱动无效窗口。</summary>
    public bool Attached => Handle != 0 && GetParent(Handle) == parent && IsWindow(icons);

    /// <summary>仅在前台普通应用完整覆盖该屏时暂停，不让桌面图标层触发暂停。</summary>
    public bool Covered
    {
        get
        {
            var top = GetForegroundWindow();
            if (top == 0 || top == parent || top == GetAncestor(icons, 2) || top == GetShellWindow()) return false;
            return GetWindowRect(top, out var rect) && rect.Left <= screen.Left && rect.Top <= screen.Top
                && rect.Right >= screen.Left + screen.Width && rect.Bottom >= screen.Top + screen.Height;
        }
    }

    /// <summary>撤下本应用创建的子窗口，原桌面随即重新可见。</summary>
    public void Dispose()
    {
        if (Handle != 0 && GetParent(Handle) == parent) DestroyWindow(Handle);
        Handle = 0;
    }

    [StructLayout(LayoutKind.Sequential)] private struct Point { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] private struct Rect { public int Left, Top, Right, Bottom; }
    private delegate bool EnumProc(nint hwnd, nint data);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint FindWindowEx(nint parent, nint after, string cls, string? title);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc callback, nint param);
    [DllImport("user32.dll")] private static extern nint SendMessageTimeout(nint hwnd, uint msg, nuint w, nint l, uint flags, uint ms, out nuint result);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool ScreenToClient(nint hwnd, ref Point point);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern nint CreateWindowEx(int ex, string cls, string title, int style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint param);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int w, int h, int flags);
    [DllImport("user32.dll", SetLastError = true)] private static extern bool SetLayeredWindowAttributes(nint hwnd, int color, byte alpha, int flags);
    [DllImport("user32.dll")] private static extern bool ShowWindow(nint hwnd, int mode);
    [DllImport("user32.dll")] private static extern bool DestroyWindow(nint hwnd);
    [DllImport("user32.dll")] private static extern nint GetParent(nint hwnd);
    [DllImport("user32.dll")] private static extern bool IsWindow(nint hwnd);
    [DllImport("user32.dll")] private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] private static extern nint GetShellWindow();
    [DllImport("user32.dll")] private static extern nint GetAncestor(nint hwnd, uint flags);
    [DllImport("user32.dll")] private static extern bool GetWindowRect(nint hwnd, out Rect rect);
}
