namespace StarBridge.Desktop;

using StarBridge.HostRuntime.Notifications;

internal static class DesktopNotificationPresentation
{
    // Called on the Dispatcher after all asynchronous and environment checks.
    internal static bool TryShow(DesktopNotification notice, Action show)
    {
        if (notice.GlobalQuietSummaryGeneration.HasValue && !notice.IsCurrent()) return false;
        show();
        return true;
    }
}
