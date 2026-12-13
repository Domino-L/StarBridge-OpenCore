using StarBridge.HostRuntime.Account;
using StarBridge.HostRuntime.Notifications;
using StarBridge.NativeBridge;

namespace StarBridge.HostRuntime;

public sealed partial class AccountBridgeRuntime
{
    private readonly PointsCreditNotices? _pointsCreditNotices;
    private readonly PointsCreditInboxObserver? _pointsCreditInbox;

    private (BridgeAccountContext? Context, long Generation) PointsCreditOwner() =>
        !_disposed && !_localBusinessRetired && PointsReadLifetime is { IsClosed: false }
            ? (_host.CurrentContext, Generation)
            : (null, Generation);

    private void QueuePointsCreditRefresh(long generation)
    {
        if (_pointsCreditNotices is null || PointsCreditOwner() is not ({ } owner, var current) ||
            generation != current || !IsPointsReadOwner(owner, generation)) return;
        var lease = PointsReadLifetime?.Enter(CancellationToken.None);
        if (lease is null) return;
        _ = Task.Run(async () =>
        {
            using (lease)
                await RefreshPointsCreditsAsync(owner, generation, poll: false, lease.Token).ConfigureAwait(false);
        });
    }

    private Task RefreshPointsCreditsAsync(BridgeAccountContext owner, long generation, bool poll, CancellationToken token)
    {
        if (_pointsCreditNotices is null || _host is not ScmAccountBridgeHost scm) return Task.CompletedTask;

        bool Current() => PointsCreditOwner() == (owner, generation) && IsPointsReadOwner(owner, generation);
        return _pointsCreditNotices.RefreshAsync(owner, generation, poll,
            ct => scm.SendPointsAsync(owner, generation, new(PointsReadEntries, Limit: PointsCreditNotices.Limit), ct),
            Current, (balance, noticeAdded) =>
            {
                _dispatcher.PublishLiveEvent(PointsChangedEvent, generation, new { schemaVersion = 1, balance });
                if (noticeAdded) PublishInboxChanged(generation, scm.InboxPushHealthy);
            }, token);
    }

    private async ValueTask<BridgeDispatchBatch> DispatchCoreAsync(BridgeEnvelope request, CancellationToken cancellationToken)
    {
        var result = await DispatchCoreRequestAsync(request, cancellationToken).ConfigureAwait(false);
        if (request.Name != AccountBridgeRequestNames.ReadNotificationInbox || _pointsCreditInbox is null ||
            result.Response.Status != BridgeResponseStatuses.Ok ||
            PointsCreditOwner() is not ({ } owner, var generation) || result.Response.SessionGeneration != generation)
            return result;

        await RefreshPointsCreditsAsync(owner, generation, poll: true, cancellationToken).ConfigureAwait(false);
        return new(_pointsCreditInbox.Append(request, result.Response, cancellationToken), result.Events);
    }
}
