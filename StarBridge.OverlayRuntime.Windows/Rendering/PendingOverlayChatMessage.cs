using System.Diagnostics.CodeAnalysis;
using StarBridge.HostRuntime.Notifications;

namespace StarBridge.Desktop;

internal sealed record PendingOverlayChatMessage<T>(T Message, DateTimeOffset ReceivedAt, long QuietActivation)
{
    internal static bool TryDequeue(Queue<PendingOverlayChatMessage<T>> queue, GlobalQuietRuntime? quiet,
        [NotNullWhen(true)] out PendingOverlayChatMessage<T>? pending)
    {
        while (queue.TryDequeue(out pending))
        {
            if (quiet?.AllowsDeferredDelivery(QuietKind.OverlayChat, pending.QuietActivation) != false)
                return true;
        }

        return false;
    }
}
