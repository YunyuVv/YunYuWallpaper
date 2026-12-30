using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace YunYu;

/// <summary>以 Windows 设备路径识别物理屏幕，序号仅用于显示。</summary>
internal record Display(string? Id, string Label, int Width, int Height, int Left = 0, int Top = 0);

/// <summary>在主窗口 STA 线程访问系统桌面，预览和下载不触发设置。</summary>
internal static class Desktop
{
    /// <summary>按 Windows SDK 中的原始顺序声明接口前五项，保留 S_FALSE 以识别已断开的屏幕。</summary>
    [ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDesktopWallpaper
    {
        // 将原图路径应用到一个屏幕或全部屏幕。
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string? id, [MarshalAs(UnmanagedType.LPWStr)] string path);
        // 保留查询槽，避免后续 COM 方法错位。
        void GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.LPWStr)] out string path);
        // 获取本次枚举的设备路径。
        void GetMonitorDevicePathAt(uint index, [MarshalAs(UnmanagedType.LPWStr)] out string id);
        // 获取系统记录的显示设备数量。
        void GetMonitorDevicePathCount(out uint count);
        // 查询连接状态和桌面像素范围。
        [PreserveSig] int GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string id, out Rect bounds);
    }

    /// <summary>与 Win32 RECT 的字段顺序一致。</summary>
    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }

    /// <summary>激活系统提供的 DesktopWallpaper COM 类。</summary>
    private static IDesktopWallpaper Connect() => (IDesktopWallpaper)Activator.CreateInstance(
        Type.GetTypeFromCLSID(new Guid("C2CF3110-460E-4FC1-B9D0-8A1C0C9CC4BD"), true)!)!;

    /// <summary>排除断开连接的设备，全屏选项以最大宽高为推荐图片尺寸。</summary>
    public static List<Display> Screens()
    {
        var api = Connect();
        try
        {
            api.GetMonitorDevicePathCount(out var count);
            List<Display> result = [];
            for (uint i = 0; i < count; i++)
            {
                api.GetMonitorDevicePathAt(i, out var id);
                if (api.GetMonitorRECT(id, out var bounds) != 0) continue;
                int w = bounds.Right - bounds.Left, h = bounds.Bottom - bounds.Top;
                if (w <= 0 || h <= 0) continue;
                string name = bounds.Left == 0 && bounds.Top == 0 ? "主屏幕" : $"显示器 {i + 1}";
                result.Add(new Display(id, $"{name}  ·  {w} × {h}", w, h, bounds.Left, bounds.Top));
            }
            if (result.Count > 1)
                result.Insert(0, new Display(null, "所有显示器", result.Max(d => d.Width), result.Max(d => d.Height)));
            return result;
        }
        finally { Marshal.ReleaseComObject(api); }
    }

    private const uint SpiSetDesktopWallpaper = 0x0014;
    private const uint SpiGetDesktopWallpaper = 0x0073;
    private const uint UpdateUserProfile = 0x01;
    private const uint BroadcastChange = 0x02;

    /// <summary>向系统提交桌面图片路径，同时通知当前会话。</summary>
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern bool SetParameter(uint action, uint size, string path, uint flags);

    /// <summary>从当前会话回读路径，不以注册表写入作为成功依据。</summary>
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    private static extern bool GetParameter(uint action, uint size, StringBuilder path, uint flags);

    /// <summary>写入前再次确认目标仍在，拔出显示器时不能误改其他屏幕。</summary>
    public static void Apply(Display display, string file)
    {
        ApplyChecked(display, Path.GetFullPath(file), Screens, SetMonitor, SetGlobal);
    }

    /// <summary>正常路径使用逐屏接口。只在文件存在且系统返回指定错误时尝试全局接口。</summary>
    internal static void ApplyChecked(Display display, string path, Func<List<Display>> screens,
        Action<string?, string> setMonitor, Func<string, string> setGlobal)
    {
        if (!File.Exists(path)) throw new FileNotFoundException("找不到壁纸文件，请重新下载或打开图片。");
        if (!screens().Any(d => d.Id == display.Id))
            throw new InvalidDataException("显示器已变更，请重新打开预览。");
        try { setMonitor(display.Id, path); }
        catch (Exception ex) when (ex.HResult == unchecked((int)0x80070002) && File.Exists(path))
        {
            // 全局接口会影响每一块屏幕。失败后重新枚举，防止热插拔扩大用户选择的范围。
            var current = screens();
            if (!current.Any(d => d.Id == display.Id))
                throw new InvalidDataException("显示器已变更，请重新打开预览。", ex);
            if (display.Id != null && current.Count != 1)
                throw new InvalidDataException("Windows 无法单独设置这块屏幕，已保留其他屏幕的壁纸。", ex);
            var actual = setGlobal(path);
            if (!string.Equals(actual, path, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Windows 未确认壁纸已切换，请重试。");
        }
    }

    /// <summary>使用系统设备路径设置指定屏幕，传空值时由系统应用到全部屏幕。</summary>
    private static void SetMonitor(string? id, string path)
    {
        var api = Connect();
        try { api.SetWallpaper(id, path); }
        finally { Marshal.ReleaseComObject(api); }
    }

    /// <summary>处理桌面 COM 接口对已存在图片误报文件不存在的系统环境。</summary>
    private static string SetGlobal(string path)
    {
        if (!SetParameter(SpiSetDesktopWallpaper, 0, path, UpdateUserProfile | BroadcastChange))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        var value = new StringBuilder(32768);
        if (!GetParameter(SpiGetDesktopWallpaper, (uint)value.Capacity, value, 0))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        return value.ToString();
    }
}
