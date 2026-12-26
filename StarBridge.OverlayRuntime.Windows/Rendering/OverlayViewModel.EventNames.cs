namespace StarBridge.Desktop;

/// <summary>An event detail and its leading display name length in UTF-16 code units.</summary>
internal readonly struct OverlayEventDetail(string text, string? displayName = null)
{
    public string Text { get; } = text;
    public int NameLength { get; } = PrefixLength(text, displayName);

    internal static int PrefixLength(string detail, string? displayName) =>
        !string.IsNullOrEmpty(displayName) && detail.StartsWith(displayName, StringComparison.Ordinal)
            ? displayName.Length : 0;
}

public sealed partial class OverlayViewModel
{
    internal void QueueGameEventNotification(
        OverlayEventNotificationTypes eventType, string title, OverlayEventDetail detail, bool important, bool positive,
        Func<bool>? isCurrent = null, Func<IReadOnlyList<PlayerRow>, OverlayEventDetail>? currentDetail = null,
        bool isDeviceLocal = false, string? contractMarkup = null)
    {
        QueueEventNotification(eventType, title, detail.Text, positive ? OnlineBrush : AlertBrush,
            important, isCurrent, currentDetail, isDeviceLocal, negative: !positive, nameLength: detail.NameLength, contractMarkup: contractMarkup);
    }
}
