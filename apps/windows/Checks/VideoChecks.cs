using System.Diagnostics;
using System.Runtime.InteropServices;
using YunYu.Core;

namespace YunYu;

/// <summary>手动实机检查，使用正式桌面播放模块，计时后销毁图层，不写入系统壁纸设置。</summary>
internal static class VideoChecks
{
    /// <summary>从公开图库取一个 MP4，只写入检查进程的独立目录。</summary>
    private static async Task<string> FetchAsync(Library library)
    {
        using var http = new HttpClient();
        using var timeout = new CancellationTokenSource(TimeSpan.FromMinutes(2));
        var catalog = new Catalog(http);
        var entries = await catalog.ListAsync("", null, null, timeout.Token);
        var video = entries.Items.First(e => e.HasVideo);
        var details = await catalog.DetailAsync(video.Id, timeout.Token);
        var asset = details.Renditions.First(a => a.IsVideo);
        Console.WriteLine($"{video.Title} · {asset.Label} · {asset.DurationMs} ms");
        return await catalog.DownloadAsync(video, asset, library, timeout.Token);
    }

    /// <summary>预热后测量各个阶段，用播放位置确认实际推进、循环和暂停。</summary>
    public static void Run(Library library)
    {
        var file = FetchAsync(library).GetAwaiter().GetResult();
        var display = Desktop.Screens().First(d => d.Id != null && d.Left == 0 && d.Top == 0);
        Console.WriteLine($"{display.Label} · PID {Environment.ProcessId} · {Environment.ProcessorCount} threads");
        using var counters = new GpuCounters();
        Sample("静态", null, 8, counters);
        using (var video = new VideoWallpaper(display, file))
        {
            Pump(3000);
            Sample("播放", video, 26, counters);
            video.SetPaused(true);
            Pump(1500);
            Sample("暂停", video, 10, counters);
            video.SetPaused(false);
            Pump(1000);
            Sample("继续", video, 5, counters);
        }
        Pump(2000);
        Sample("停止", null, 6, counters);
    }

    /// <summary>按逻辑处理器总量归一化 CPU，内存记录进程工作集，GPU 各引擎单独统计。</summary>
    private static void Sample(string phase, VideoWallpaper? video, int seconds, GpuCounters counters)
    {
        using var process = Process.GetCurrentProcess();
        var initial = video?.Position.TotalSeconds ?? 0;
        var last = initial;
        var clock = Stopwatch.StartNew();
        var cpu = process.TotalProcessorTime;
        double memory = 0, progress = 0;
        int loops = 0;
        var samples = new Dictionary<string, double>();
        counters.Read();
        for (int i = 0; i < seconds; i++)
        {
            Pump(1000);
            if (video is { Attached: false }) throw new InvalidOperationException("桌面图层已丢失");
            var position = video?.Position.TotalSeconds ?? 0;
            if (position < last - .2) loops++;
            progress += Math.Max(0, position - last);
            last = position;
            process.Refresh();
            memory += process.WorkingSet64 / 1048576.0;
            foreach (var (name, value) in counters.Read())
                samples[name] = samples.GetValueOrDefault(name) + value;
        }
        var percent = (process.TotalProcessorTime - cpu).TotalSeconds * 100 / clock.Elapsed.TotalSeconds / Environment.ProcessorCount;
        var gpu = string.Join(" ", samples.OrderBy(k => k.Key).Select(k => $"{k.Key}={k.Value / seconds:F2}%"));
        Console.WriteLine($"{phase} {clock.Elapsed.TotalSeconds:F1}s CPU={percent:F2}% WS={memory / seconds:F1}MiB {gpu} 进度={initial:F2}→{last:F2} 循环={loops}");
        if (video != null && (video.Paused ? progress > 0.25 : progress < 1))
            throw new InvalidOperationException("播放进度与状态不符");
    }

    /// <summary>让独立 STA 线程正常分发系统和合成器消息，等待期间不忙轮询。</summary>
    private static void Pump(int ms)
    {
        var timer = Stopwatch.StartNew();
        while (timer.ElapsedMilliseconds < ms)
        {
            while (PeekMessage(out var msg, 0, 0, 0, 1))
            {
                TranslateMessage(ref msg);
                DispatchMessage(ref msg);
            }
            MsgWaitForMultipleObjectsEx(0, 0, (uint)Math.Max(1, ms - timer.ElapsedMilliseconds), 0x04FF, 4);
        }
    }

    [StructLayout(LayoutKind.Sequential)] private struct Message { public nint Window; public uint Code; public nuint W; public nint L; public uint Time; public int X, Y; public uint Reserved; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool PeekMessage(out Message msg, nint hwnd, uint min, uint max, uint remove);
    [DllImport("user32.dll")] private static extern bool TranslateMessage(ref Message msg);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern nint DispatchMessage(ref Message msg);
    [DllImport("user32.dll")] private static extern uint MsgWaitForMultipleObjectsEx(uint count, nint handles, uint ms, uint mask, uint flags);
}

/// <summary>用系统性能计数器读取本进程的 GPU 引擎利用率，不将整机其他应用计入。</summary>
internal sealed class GpuCounters : IDisposable
{
    private readonly nint query;
    private readonly nint counter;
    private readonly string prefix = $"pid_{Environment.ProcessId}_";

    /// <summary>英文计数器路径不受 Windows 显示语言影响。</summary>
    public GpuCounters()
    {
        if (PdhOpenQueryW(null, 0, out query) == 0)
            PdhAddEnglishCounterW(query, @"\GPU Engine(*)\Utilization Percentage", 0, out counter);
    }

    /// <summary>逐引擎统计相邻采样差，多个硬件节点保留最高值。</summary>
    public Dictionary<string, double> Read()
    {
        var result = new Dictionary<string, double>();
        if (counter == 0 || PdhCollectQueryData(query) != 0) return result;
        uint bytes = 0;
        PdhGetFormattedCounterArrayW(counter, 0x200, ref bytes, out _, 0);
        if (bytes == 0) return result;
        var data = Marshal.AllocHGlobal(checked((int)bytes));
        try
        {
            if (PdhGetFormattedCounterArrayW(counter, 0x200, ref bytes, out var count, data) != 0) return result;
            for (var i = 0; i < count; i++)
            {
                var item = Marshal.PtrToStructure<Item>(data + i * Marshal.SizeOf<Item>());
                var name = Marshal.PtrToStringUni(item.Name);
                if (name == null || !name.StartsWith(prefix) || item.Status > 1) continue;
                var engine = name.Split("engtype_")[^1];
                if (engine is "3D" or "Copy" || engine.StartsWith("Video") || item.Value > 0.01)
                    result[engine] = Math.Max(result.GetValueOrDefault(engine), item.Value);
            }
        }
        finally { Marshal.FreeHGlobal(data); }
        return result;
    }

    /// <summary>结束本次采样。</summary>
    public void Dispose() { if (query != 0) PdhCloseQuery(query); }

    [StructLayout(LayoutKind.Sequential)] private struct Item { public nint Name; public uint Status; public double Value; }
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] private static extern uint PdhOpenQueryW(string? source, nuint data, out nint query);
    [DllImport("pdh.dll", CharSet = CharSet.Unicode)] private static extern uint PdhAddEnglishCounterW(nint query, string name, nuint data, out nint counter);
    [DllImport("pdh.dll")] private static extern uint PdhCollectQueryData(nint query);
    [DllImport("pdh.dll")] private static extern uint PdhGetFormattedCounterArrayW(nint counter, uint format, ref uint size, out uint count, nint data);
    [DllImport("pdh.dll")] private static extern uint PdhCloseQuery(nint query);
}
