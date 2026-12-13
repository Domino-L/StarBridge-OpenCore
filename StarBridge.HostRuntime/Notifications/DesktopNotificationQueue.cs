namespace StarBridge.HostRuntime.Notifications;

internal static class DesktopNotificationQueue
{
    public static async Task DrainAsync(Queue<DesktopNotification> pending, Func<bool> canDrain,
        Func<DesktopNotification, bool> allowed, Func<string> suppressionReason,
        Func<DesktopNotification, Action?, Task> show)
    {
        // Each entry gets one attempt per tick, including entries deferred again while showing.
        for (var remaining = pending.Count; remaining > 0 && canDrain() && pending.TryDequeue(out var notice); remaining--)
        {
            if (!notice.IsCurrent())
            {
                notice.ReportDiagnostic("expired");
                continue;
            }

            Action? defer = notice.DeferWhileSuppressed ? () => pending.Enqueue(notice) : null;
            if (!allowed(notice))
            {
                notice.ReportDiagnostic(suppressionReason());
                defer?.Invoke();
                continue;
            }

            await show(notice, defer);
        }
    }
}
