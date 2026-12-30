namespace YunYu.Core;

/// <summary>暂停条件各自独立，优先展示手动暂停，不让自动恢复覆盖用户意图。</summary>
public static class PlaybackPolicy
{
    /// <summary>仅当所有暂停条件都解除时返回空字符串，允许播放。</summary>
    public static string PauseReason(bool manual, bool preview, bool energySaver, bool covered) =>
        manual ? "已暂停" : preview ? "预览中" : energySaver ? "节电暂停" : covered ? "全屏暂停" : "";
}
